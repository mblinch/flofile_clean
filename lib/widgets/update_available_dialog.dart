import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/appcast_update_service.dart';
import '../theme/ff_tokens.dart';
import '../utils/open_external_url.dart';
import 'app_styled_dialogs.dart';
import 'flo_boot_splash.dart';
import 'top_toast.dart';

/// Preview the nag without publishing a release:
/// `flutter run -d macos --dart-define=FLO_FAKE_UPDATE=true`
const bool _kFakeUpdate = bool.fromEnvironment('FLO_FAKE_UPDATE');

/// How often a running app re-checks the feed.
const Duration _kRecheckEvery = Duration(minutes: 30);

/// "Remind me later" buys this much quiet. The title-bar pill stays.
const Duration _kSnoozeFor = Duration(hours: 2);

/// What Sparkle is doing with the update right now (macOS). Sent by the
/// native driver so the app can draw the steps itself.
class UpdateInstallState {
  const UpdateInstallState({
    required this.phase,
    this.progress,
    this.version,
    this.message,
    this.received,
    this.total,
  });

  /// checking · downloading · extracting · ready · installing · upToDate · error
  final String phase;

  /// 0–1, or null when the step has no measurable progress.
  final double? progress;
  final String? version;
  final String? message;
  final int? received;
  final int? total;
}

/// Finds new builds and makes sure nobody can miss them:
///  • an update dialog at launch (every launch) and again whenever a snooze
///    runs out,
///  • a small pill in the title bar that stays until the update is installed,
///  • on macOS, a dock badge plus a single dock bounce.
///
/// On macOS "Update now" hands off to Sparkle (user-initiated, so a version
/// someone once skipped in Sparkle still shows). On Windows it opens the
/// download.
class AppUpdateCoordinator {
  AppUpdateCoordinator._();

  static const _native = MethodChannel('caption_writer/updater');

  /// Last newer release we saw, so launch can nag even before (or without)
  /// a network answer.
  static const _cacheKey = 'appUpdate.latestRelease';

  /// Retry schedule for the launch check when the feed can't be reached.
  static const _launchRetries = <Duration>[
    Duration.zero,
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 3),
  ];

  /// Non-null while a newer build than the running one is on the feed.
  static final ValueNotifier<AppcastRelease?> available =
      ValueNotifier<AppcastRelease?>(null);

  /// Running app's version, for "you're on X" copy.
  static final ValueNotifier<String?> currentVersion =
      ValueNotifier<String?>(null);

  /// Non-null while an install is under way (drives [UpdateInstallDialog]).
  static final ValueNotifier<UpdateInstallState?> installState =
      ValueNotifier<UpdateInstallState?>(null);
  static bool _installDialogOpen = false;

  static GlobalKey<NavigatorState>? _navigatorKey;
  static bool _started = false;
  // Held so they live for the process.
  // ignore: unused_field
  static Timer? _timer;
  // ignore: unused_field
  static AppLifecycleListener? _lifecycle;
  static DateTime? _lastCheck;
  static DateTime? _snoozedUntil;
  static bool _dialogOpen = false;
  static int? _currentBuild;

  static bool get supported => AppcastUpdateService.shouldUseDartChecker;

  /// Launch: always tell the user about a newer build once the app is up.
  ///
  /// 1. A newer release remembered from an earlier run shows the pill at once.
  /// 2. Waits for the launch animation to finish (so the dialog isn't hidden
  ///    under the rocket), then asks the feed — bypassing the CDN cache — and
  ///    retries for a few minutes if the network isn't there yet.
  /// 3. Shows the dialog from the fresh answer, or from the remembered
  ///    release if the feed never answered.
  static Future<void> checkOnStartup(
    BuildContext context, {
    GlobalKey<NavigatorState>? navigatorKey,
  }) async {
    if (_started || !supported) return;
    _started = true;
    _navigatorKey = navigatorKey;
    if (!kIsWeb && Platform.isMacOS) {
      _native.setMethodCallHandler(_onNative);
    }
    await _loadCurrentVersion();

    final cached = await _readCache();
    if (cached != null && _isNewer(cached)) {
      _setAvailable(cached);
    }

    _timer = Timer.periodic(_kRecheckEvery, (_) => _backgroundCheck());
    _lifecycle = AppLifecycleListener(
      onResume: () {
        final last = _lastCheck;
        if (last == null ||
            DateTime.now().difference(last) > const Duration(minutes: 10)) {
          _backgroundCheck();
        }
      },
    );

    await _waitForLaunchToSettle();

    for (final wait in _launchRetries) {
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      final latest = await _fetchLatest();
      if (latest == null) continue; // feed unreachable: try again
      await _apply(latest, showDialog: true);
      return;
    }
    // Feed never answered: fall back to what we remembered.
    final remembered = available.value;
    if (remembered != null) await _promptWhenReady(remembered);
  }

  /// Manual "Check for updates…" from Preferences.
  static Future<void> checkNow(
    BuildContext context, {
    bool silentIfCurrent = false,
  }) async {
    if (_currentBuild == null) await _loadCurrentVersion();
    final latest = await _fetchLatest();
    if (!context.mounted) return;
    if (latest != null && _isNewer(latest)) {
      await _apply(latest, showDialog: false);
      if (context.mounted) await _showTakeover(context, latest);
      return;
    }
    if (latest != null) await _apply(latest, showDialog: false);
    if (silentIfCurrent || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          latest == null ? 'Couldn’t check for updates' : 'You’re up to date',
        ),
        content: Text(
          latest == null
              ? 'FloFile couldn’t reach the update server. Check your '
                  'connection and try again.'
              : 'FloFile ${currentVersion.value ?? ''} is the newest build.'
                  .replaceAll('  ', ' '),
        ),
        actions: [
          ElevatedGreyButton(
            label: 'OK',
            fontSize: 11,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      ),
    );
  }

  /// Start the install. macOS → Sparkle, drawn in-app by
  /// [UpdateInstallDialog]; Windows → download page.
  static Future<void> installNow() async {
    final release = available.value;
    if (_kFakeUpdate && !kIsWeb && Platform.isMacOS) {
      unawaited(_fakeInstall(release));
      return;
    }
    if (!kIsWeb && Platform.isMacOS && !_kFakeUpdate) {
      try {
        await _native.invokeMethod<void>('showUpdater');
        return;
      } catch (e) {
        debugPrint('[Update] Sparkle hand-off failed: $e');
      }
    }
    if (release != null) await openExternalUrl(release.downloadUrl);
  }

  static Future<dynamic> _onNative(MethodCall call) async {
    if (call.method != 'installState') return null;
    final m = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
    final phase = m['phase'] as String? ?? 'dismissed';
    if (phase == 'dismissed') {
      installState.value = null;
      return null;
    }
    _setInstallState(
      UpdateInstallState(
        phase: phase,
        progress: (m['progress'] as num?)?.toDouble(),
        version: m['version'] as String?,
        message: m['message'] as String?,
        received: (m['received'] as num?)?.toInt(),
        total: (m['total'] as num?)?.toInt(),
      ),
    );
    return null;
  }

  static void _setInstallState(UpdateInstallState state) {
    installState.value = state;
    unawaited(_showInstallDialog());
  }

  static Future<void> _showInstallDialog() async {
    if (_installDialogOpen) return;
    final ctx = _navigatorKey?.currentContext;
    if (ctx == null || !ctx.mounted) return;
    _installDialogOpen = true;
    await showGeneralDialog<void>(
      context: ctx,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (ctx, _, __) => const UpdateInstallDialog(),
      transitionBuilder: (ctx, anim, _, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    _installDialogOpen = false;
  }

  /// "Install and Relaunch": quit, swap the app, reopen.
  static void installRelaunch() {
    if (_kFakeUpdate) {
      final v = installState.value?.version;
      installState.value = UpdateInstallState(phase: 'installing', version: v);
      Future<void>.delayed(
        const Duration(seconds: 2),
        () => installState.value = null,
      );
      return;
    }
    _sendInstall('installRelaunch');
  }

  /// Keep working; Sparkle installs the downloaded build when the app quits.
  static void installLater() => _sendInstall('installLater');

  /// Stop a check or download in progress.
  static void installCancel() => _sendInstall('installCancel');

  /// Close an "up to date" / error message.
  static void installAcknowledge() => _sendInstall('installAcknowledge');

  static void _sendInstall(String method) {
    if (_kFakeUpdate) {
      installState.value = null;
      return;
    }
    // Sparkle answers with "dismissed" where that ends the install; clear
    // here too so the dialog can never get stuck if it doesn't.
    if (method != 'installRelaunch') installState.value = null;
    _native.invokeMethod<void>(method).catchError((Object e) {
      debugPrint('[Update] $method failed: $e');
      installState.value = null;
    });
  }

  /// FLO_FAKE_UPDATE: walk through the install steps without Sparkle.
  static Future<void> _fakeInstall(AppcastRelease? release) async {
    final v = release?.shortVersion;
    const total = 48 * 1024 * 1024;
    bool alive() => installState.value != null;
    _setInstallState(UpdateInstallState(phase: 'checking', version: v));
    await Future<void>.delayed(const Duration(milliseconds: 700));
    for (var i = 0; i <= 40 && alive(); i++) {
      _setInstallState(
        UpdateInstallState(
          phase: 'downloading',
          version: v,
          progress: i / 40,
          received: total * i ~/ 40,
          total: total,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 70));
    }
    for (var i = 0; i <= 10 && alive(); i++) {
      _setInstallState(
        UpdateInstallState(phase: 'extracting', version: v, progress: i / 10),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    if (alive()) {
      _setInstallState(UpdateInstallState(phase: 'ready', version: v));
    }
  }

  static Future<void> _loadCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      currentVersion.value = info.version;
      _currentBuild = int.tryParse(info.buildNumber.trim()) ?? 0;
    } catch (_) {
      _currentBuild ??= 0;
    }
  }

  static bool _isNewer(AppcastRelease release) =>
      release.buildNumber > (_currentBuild ?? 0);

  /// Newest release on the feed, or null if the feed couldn't be read.
  static Future<AppcastRelease?> _fetchLatest() async {
    _lastCheck = DateTime.now();
    if (_kFakeUpdate) {
      return AppcastRelease(
        buildNumber: 99999,
        shortVersion: '9.9.9',
        downloadUrl: 'https://github.com/mblinch/flofile_clean/releases',
        notes:
            'Faster transmit queue\nNew roster search\nFixes for card ingest',
        publishedAt: DateTime.now().subtract(const Duration(days: 4)),
      );
    }
    return AppcastUpdateService.instance.fetchLatest(bypassCache: true);
  }

  /// Record what the feed said; nag if it's newer than us.
  static Future<void> _apply(
    AppcastRelease latest, {
    required bool showDialog,
  }) async {
    if (!_isNewer(latest)) {
      // Up to date (or the update was installed): clear everything.
      available.value = null;
      await _writeCache(null);
      _setBadge(null);
      return;
    }
    final isNew = available.value?.buildNumber != latest.buildNumber;
    await _writeCache(latest);
    _setAvailable(latest);
    if (isNew) unawaited(_poke());
    if (showDialog) await _promptWhenReady(latest);
  }

  static Future<void> _backgroundCheck() async {
    final latest = await _fetchLatest();
    if (latest == null) return;
    await _apply(latest, showDialog: true);
  }

  /// Shows the dialog unless snoozed; waits briefly for a navigator.
  static Future<void> _promptWhenReady(AppcastRelease release) async {
    final snooze = _snoozedUntil;
    if (snooze != null && DateTime.now().isBefore(snooze)) return;
    for (var i = 0; i < 30; i++) {
      final ctx = _navigatorKey?.currentContext;
      if (ctx != null && ctx.mounted) {
        await _showTakeover(ctx, release);
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  /// Wait for the boot rocket to get out of the way (max 25 s).
  static Future<void> _waitForLaunchToSettle() async {
    if (!FloLaunchRoot.settled.value) {
      final done = Completer<void>();
      void listener() {
        if (FloLaunchRoot.settled.value && !done.isCompleted) done.complete();
      }

      FloLaunchRoot.settled.addListener(listener);
      await done.future.timeout(const Duration(seconds: 25), onTimeout: () {});
      FloLaunchRoot.settled.removeListener(listener);
    }
    // Let the hub finish fading in.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
  }

  static Future<AppcastRelease?> _readCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return AppcastRelease(
        buildNumber: m['build'] as int,
        shortVersion: m['version'] as String? ?? '',
        downloadUrl: m['url'] as String,
        notes: m['notes'] as String?,
        publishedAt: m['published'] == null
            ? null
            : DateTime.tryParse(m['published'] as String),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeCache(AppcastRelease? r) async {
    if (_kFakeUpdate) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (r == null) {
        await prefs.remove(_cacheKey);
        return;
      }
      await prefs.setString(
        _cacheKey,
        jsonEncode({
          'build': r.buildNumber,
          'version': r.shortVersion,
          'url': r.downloadUrl,
          'notes': r.notes,
          'published': r.publishedAt?.toIso8601String(),
        }),
      );
    } catch (_) {}
  }

  static void _setAvailable(AppcastRelease release) {
    available.value = release;
    _setBadge('NEW');
  }

  static void _setBadge(String? label) {
    if (kIsWeb || !Platform.isMacOS) return;
    _native.invokeMethod<void>('setBadge', label).catchError((_) {});
  }

  /// Bounce the dock icon (macOS) so a backgrounded app still gets noticed.
  static Future<void> _poke() async {
    if (kIsWeb || !Platform.isMacOS) return;
    try {
      await _native.invokeMethod<void>('requestAttention');
    } catch (_) {}
  }

  static Future<void> _showTakeover(
    BuildContext context,
    AppcastRelease release,
  ) async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    final later = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      transitionDuration: const Duration(milliseconds: 420),
      pageBuilder: (ctx, _, __) => UpdateTakeoverDialog(release: release),
      transitionBuilder: (ctx, anim, _, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    _dialogOpen = false;
    if (later == true) {
      _snoozedUntil = DateTime.now().add(_kSnoozeFor);
    }
  }
}

/// Back-compat entry point.
Future<void> showUpdateAvailableDialog(
  BuildContext context, {
  required AppcastRelease release,
}) =>
    AppUpdateCoordinator._showTakeover(context, release);

// ---------------------------------------------------------------------------
// Takeover dialog
// ---------------------------------------------------------------------------

class UpdateTakeoverDialog extends StatelessWidget {
  const UpdateTakeoverDialog({super.key, required this.release});

  final AppcastRelease release;

  @override
  Widget build(BuildContext context) {
    final current = AppUpdateCoordinator.currentVersion.value;
    final notes = release.notes;
    final version =
        release.shortVersion.isEmpty ? release.label : release.shortVersion;

    void install() {
      Navigator.of(context).pop(false);
      AppUpdateCoordinator.installNow();
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter): install},
      child: Focus(
        autofocus: true,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: 460,
              decoration: BoxDecoration(
                color: FfTokens.nocturneEl,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: FfTokens.nocturneLn2),
                boxShadow: [
                  BoxShadow(
                    color: FfTokens.sessionMenuShadow,
                    blurRadius: 40,
                    offset: Offset(0, 16),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: FfTokens.nocturneAccentSoft,
                          borderRadius: BorderRadius.circular(12),
                          border:
                              Border.all(color: FfTokens.nocturneAccentEdge),
                        ),
                        alignment: Alignment.center,
                        child: PhosphorIcon(
                          PhosphorIconsFill.rocketLaunch,
                          size: 22,
                          color: FfTokens.bylinePreview,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'FloFile $version is available',
                              style: TextStyle(
                                color: FfTokens.nocturneTx,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [
                                if (current != null) 'You’re on $current',
                                _releasedCopy(release),
                              ].whereType<String>().join(' · '),
                              style: TextStyle(
                                color: FfTokens.nocturneT2,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Updating takes about a minute. Your sessions, captions '
                    'and FTP settings stay put.',
                    style: TextStyle(
                      color: FfTokens.nocturneT2,
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                  if (notes != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: FfTokens.nocturneSf,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: FfTokens.nocturneLn),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'WHAT’S NEW',
                            style: TextStyle(
                              color: FfTokens.nocturneT3,
                              fontSize: 10.5,
                              letterSpacing: 1.2,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 150),
                            child: SingleChildScrollView(
                              child: Text(
                                notes,
                                style: TextStyle(
                                  color: FfTokens.nocturneTx,
                                  fontSize: 13,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  _AccentButton(label: 'Update now', onPressed: install),
                  const SizedBox(height: 6),
                  Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      style: TextButton.styleFrom(
                        foregroundColor: FfTokens.nocturneT2,
                      ),
                      child: const Text(
                        'Remind me later',
                        style: TextStyle(fontSize: 12.5),
                      ),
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
}

String? _releasedCopy(AppcastRelease release) {
  final published = release.publishedAt;
  if (published == null) return null;
  final days = DateTime.now().toUtc().difference(published).inDays;
  if (days <= 0) return 'Released today';
  if (days == 1) return 'Released yesterday';
  return 'Released $days days ago';
}

class _AccentButton extends StatefulWidget {
  const _AccentButton({
    required this.label,
    required this.onPressed,
    this.icon = PhosphorIconsBold.arrowCircleUp,
    this.secondary = false,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;

  /// Quiet outlined look for the non-primary choice.
  final bool secondary;

  @override
  State<_AccentButton> createState() => _AccentButtonState();
}

class _AccentButtonState extends State<_AccentButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 42,
          width: double.infinity,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.secondary
                ? (_hover ? FfTokens.nocturneHv : FfTokens.nocturneSf)
                : (_hover ? FfTokens.accentHover : FfTokens.nocturneAc),
            borderRadius: BorderRadius.circular(10),
            border: widget.secondary
                ? Border.all(color: FfTokens.nocturneLn2)
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                PhosphorIcon(
                  widget.icon!,
                  size: 17,
                  color: widget.secondary ? FfTokens.nocturneTx : Colors.white,
                ),
                const SizedBox(width: 8),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  color: widget.secondary ? FfTokens.nocturneTx : Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Install progress (replaces Sparkle's own "Updating FloFile" window)
// ---------------------------------------------------------------------------

/// Download → unpack → "Install and Relaunch", in the same card style as
/// [UpdateTakeoverDialog]. Follows [AppUpdateCoordinator.installState] and
/// closes itself when that goes back to null.
class UpdateInstallDialog extends StatefulWidget {
  const UpdateInstallDialog({super.key});

  @override
  State<UpdateInstallDialog> createState() => _UpdateInstallDialogState();
}

class _UpdateInstallDialogState extends State<UpdateInstallDialog> {
  /// Last real state, kept so the card doesn't blank while it fades out.
  UpdateInstallState? _last = AppUpdateCoordinator.installState.value;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    AppUpdateCoordinator.installState.addListener(_onState);
    if (_last == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _close());
    }
  }

  @override
  void dispose() {
    AppUpdateCoordinator.installState.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    final state = AppUpdateCoordinator.installState.value;
    if (state == null) {
      _close();
    } else if (mounted) {
      setState(() => _last = state);
    }
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    final route = ModalRoute.of(context);
    if (route == null) return;
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).removeRoute(route);
    }
  }

  static String _mb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final state = _last ?? const UpdateInstallState(phase: 'checking');
    final name = state.version == null || state.version!.isEmpty
        ? 'FloFile'
        : 'FloFile ${state.version}';

    late final String title;
    late final String detail;
    var showBar = true;
    var icon = PhosphorIconsFill.rocketLaunch;
    switch (state.phase) {
      case 'checking':
        title = 'Checking for updates…';
        detail = 'Talking to the update server.';
      case 'downloading':
        title = 'Downloading $name';
        final got = state.received, total = state.total;
        detail = (got != null && total != null && total > 0)
            ? '${_mb(got)} of ${_mb(total)}'
            : 'Starting download…';
      case 'extracting':
        title = 'Getting $name ready';
        detail = 'Unpacking and checking the download.';
      case 'ready':
        title = 'Ready to install';
        detail = '$name is downloaded. FloFile will close and reopen on '
            'the new version. Your sessions, captions and FTP settings '
            'stay put.';
      case 'installing':
        title = 'Installing $name…';
        detail = 'FloFile will reopen in a moment.';
      case 'upToDate':
        title = 'You’re up to date';
        detail = 'This is the newest build of FloFile.';
        showBar = false;
        icon = PhosphorIconsFill.checkCircle;
      default:
        title = 'Update didn’t go through';
        detail = state.message ?? 'Something went wrong. Please try again.';
        showBar = false;
        icon = PhosphorIconsFill.warningCircle;
    }

    final ready = state.phase == 'ready';
    final message = state.phase == 'upToDate' || state.phase == 'error';
    final cancellable =
        state.phase == 'checking' || state.phase == 'downloading';
    // Ready shows a full bar; steps without a number show a moving one.
    final double? barValue = ready ? 1.0 : state.progress;

    return CallbackShortcuts(
      bindings: {
        if (ready)
          const SingleActivator(LogicalKeyboardKey.enter):
              AppUpdateCoordinator.installRelaunch,
        if (message)
          const SingleActivator(LogicalKeyboardKey.enter):
              AppUpdateCoordinator.installAcknowledge,
      },
      child: Focus(
        autofocus: true,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: 440,
              decoration: BoxDecoration(
                color: FfTokens.nocturneEl,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: FfTokens.nocturneLn2),
                boxShadow: [
                  BoxShadow(
                    color: FfTokens.sessionMenuShadow,
                    blurRadius: 40,
                    offset: const Offset(0, 16),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: FfTokens.nocturneAccentSoft,
                          borderRadius: BorderRadius.circular(12),
                          border:
                              Border.all(color: FfTokens.nocturneAccentEdge),
                        ),
                        alignment: Alignment.center,
                        child: PhosphorIcon(
                          icon,
                          size: 22,
                          color: FfTokens.bylinePreview,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                color: FfTokens.nocturneTx,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              detail,
                              style: TextStyle(
                                color: FfTokens.nocturneT2,
                                fontSize: 12.5,
                                height: 1.45,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (showBar) ...[
                    const SizedBox(height: 20),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: barValue,
                        minHeight: 6,
                        backgroundColor: FfTokens.nocturneSf,
                        valueColor:
                            AlwaysStoppedAnimation<Color>(FfTokens.nocturneAc),
                      ),
                    ),
                  ],
                  if (ready) ...[
                    const SizedBox(height: 22),
                    _AccentButton(
                      label: 'Install and Relaunch',
                      icon: PhosphorIconsBold.arrowsClockwise,
                      onPressed: AppUpdateCoordinator.installRelaunch,
                    ),
                    const SizedBox(height: 6),
                    Center(
                      child: TextButton(
                        onPressed: AppUpdateCoordinator.installLater,
                        style: TextButton.styleFrom(
                          foregroundColor: FfTokens.nocturneT2,
                        ),
                        child: const Text(
                          'Install when I quit',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ] else if (message) ...[
                    const SizedBox(height: 22),
                    _AccentButton(
                      label: 'OK',
                      icon: null,
                      secondary: true,
                      onPressed: AppUpdateCoordinator.installAcknowledge,
                    ),
                  ] else if (cancellable) ...[
                    const SizedBox(height: 10),
                    Center(
                      child: TextButton(
                        onPressed: AppUpdateCoordinator.installCancel,
                        style: TextButton.styleFrom(
                          foregroundColor: FfTokens.nocturneT2,
                        ),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Title-bar pill
// ---------------------------------------------------------------------------

/// Wraps the whole app. Once an update is known, a small pill floats in the
/// centre of the title bar until the user installs it. It sits on top of
/// the app (nothing moves) and uses the app's own colours.
class UpdateNagBanner extends StatelessWidget {
  const UpdateNagBanner({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        ListenableBuilder(
          listenable: Listenable.merge([
            AppUpdateCoordinator.available,
            TopToastSlot.showing,
            TopToastSlot.tipShowing,
          ]),
          builder: (context, _) {
            final release = AppUpdateCoordinator.available.value;
            // A toast or tip uses the same spot: step aside until it's gone.
            final covered =
                TopToastSlot.showing.value || TopToastSlot.tipShowing.value;
            return Positioned(
              top: 6,
              left: 0,
              right: 0,
              child: Center(
                child: IgnorePointer(
                  ignoring: covered,
                  child: AnimatedOpacity(
                    opacity: covered ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      child: release == null
                          ? const SizedBox.shrink()
                          : _UpdatePill(release: release),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _UpdatePill extends StatefulWidget {
  const _UpdatePill({required this.release});

  final AppcastRelease release;

  @override
  State<_UpdatePill> createState() => _UpdatePillState();
}

class _UpdatePillState extends State<_UpdatePill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  )..repeat(reverse: true);
  bool _hover = false;

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final version =
        release.shortVersion.isEmpty ? release.label : release.shortVersion;
    return Material(
      color: Colors.transparent,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: AppUpdateCoordinator.installNow,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 24,
            padding: const EdgeInsets.only(left: 9, right: 4),
            decoration: BoxDecoration(
              color: _hover ? FfTokens.nocturneHv : FfTokens.nocturneAccentSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: FfTokens.nocturneAccentEdge),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Soft breathing dot so it catches the eye without shouting.
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) => Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: FfTokens.bylinePreview,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: FfTokens.bylinePreview
                              .withValues(alpha: 0.2 + 0.5 * _pulse.value),
                          blurRadius: 2 + 6 * _pulse.value,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'FloFile $version is available',
                  style: TextStyle(
                    color: FfTokens.nocturneTx,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  height: 18,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _hover ? FfTokens.accentHover : FfTokens.nocturneAc,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Text(
                    'Update',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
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
}
