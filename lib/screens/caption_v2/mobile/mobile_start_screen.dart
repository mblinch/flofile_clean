import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/flofile_storage_service.dart';
import '../../../theme/ff_panel.dart';
import '../../../widgets/flo_boot_splash.dart';
import '../../../widgets/flo_loading_rocket.dart';
import '../data/team_abbrev.dart';
import 'mobile_design.dart';
import 'mobile_past_folders_sheet.dart';

/// Phone open hub — match `Mobile Start Screen.html` Redesign / First run.
///
/// Overlays start options on the continuing [FloLaunchRoot] starfield after
/// the boot rocket parks top-right. Does **not** mount a second [FloLoadingRocket].
class MobileStartScreen extends StatefulWidget {
  const MobileStartScreen({
    super.key,
    required this.onNewCaptionSession,
    required this.onRemoteControl,
    required this.onIngest,
    required this.onTagToFtp,
    required this.onOpenGameFolder,
    this.onOpenSettings,
    this.remoteStatus = 'Not connected',
    this.remoteLive = false,
    this.remotePending = false,
  });

  final VoidCallback onNewCaptionSession;
  final VoidCallback onRemoteControl;
  final VoidCallback onIngest;

  /// Ingest locked photos and FTP them straight away (no session).
  final VoidCallback onTagToFtp;
  final ValueChanged<String> onOpenGameFolder;
  final VoidCallback? onOpenSettings;

  /// Live connection status shown under Remote (Looking… / Connected · Mac…).
  final String remoteStatus;

  /// Green status dot when paired with desktop.
  final bool remoteLive;

  /// Gold status dot while scanning / pairing.
  final bool remotePending;

  @override
  State<MobileStartScreen> createState() => _MobileStartScreenState();
}

class _MobileStartScreenState extends State<MobileStartScreen>
    with SingleTickerProviderStateMixin {
  List<FloFileGameFolder>? _folders;
  bool _loadingFolders = true;

  late final AnimationController _overlayFade;
  bool _exitScheduled = false;

  @override
  void initState() {
    super.initState();
    _overlayFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    FloLoadingRocket.departed.addListener(_onDepartedChanged);
    FloLaunchRoot.replaying.addListener(_onReplayingChanged);
    unawaited(_loadFolders());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_exitScheduled) return;
    _exitScheduled = true;
    // Hub mount == ready: ask FloLaunchRoot to fly the continuous rocket off.
    if (MediaQuery.disableAnimationsOf(context)) {
      FloLaunchRoot.playHubExit();
      _revealOverlay(immediate: true);
    } else if (FloLoadingRocket.departed.value || !FloLoadingRocket.hasActive) {
      // Hero already gone (auth dismiss race) — solid hub immediately.
      FloLaunchRoot.playHubExit();
      _revealOverlay(immediate: true);
    } else {
      // Extra in-stars bobbing even if the hub mounts early after minSplash.
      final cruise = FloLaunchRoot.hubCruiseDelay();
      Future<void>.delayed(cruise, () {
        if (!mounted) return;
        FloLaunchRoot.playHubExit();
        // Reveal during fly-off so options are never stuck at opacity 0 behind
        // an opaque MaterialApp canvas once the rocket moves under the hub.
        _revealOverlay();
      });
      // Hard fallback: never leave options at opacity 0 forever.
      Future<void>.delayed(cruise + const Duration(milliseconds: 1200), () {
        if (mounted) _revealOverlay();
      });
    }
  }

  void _revealOverlay({bool immediate = false}) {
    if (!mounted || FloLaunchRoot.replaying.value) return;
    if (_overlayFade.value >= 1) return;
    if (immediate) {
      _overlayFade.value = 1;
    } else {
      _overlayFade.forward();
    }
  }

  void _onDepartedChanged() {
    if (!mounted || !FloLoadingRocket.departed.value) return;
    if (FloLaunchRoot.replaying.value) return;
    _revealOverlay();
  }

  void _onReplayingChanged() {
    if (!mounted) return;
    if (FloLaunchRoot.replaying.value) {
      _overlayFade.reverse();
    }
  }

  void _replayIntro() {
    FloLaunchRoot.replayIntro();
  }

  @override
  void dispose() {
    FloLoadingRocket.departed.removeListener(_onDepartedChanged);
    FloLaunchRoot.replaying.removeListener(_onReplayingChanged);
    _overlayFade.dispose();
    super.dispose();
  }

  Future<void> _loadFolders() async {
    setState(() => _loadingFolders = true);
    try {
      final folders = await FloFileStorage.listGameFolders();
      if (!mounted) return;
      setState(() {
        _folders = folders;
        _loadingFolders = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _folders = const [];
        _loadingFolders = false;
      });
    }
  }

  Future<void> _openAll() async {
    final result = await showMobilePastFoldersSheet(context: context);
    if (!mounted || result == null) return;
    switch (result.action) {
      case MobilePastFoldersAction.open:
        final path = result.folderPath?.trim() ?? '';
        if (path.isNotEmpty) widget.onOpenGameFolder(path);
      case MobilePastFoldersAction.deleted:
        await _loadFolders();
      case MobilePastFoldersAction.browse:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final dateLabel = DateFormat('EEEE, MMMM d').format(now);
    final folders = _folders ?? const <FloFileGameFolder>[];
    final recent = folders.take(5).toList();
    final empty = !_loadingFolders && recent.isEmpty;
    // Transparent so FloLaunchRoot's continuing starfield shows through.
    return ValueListenableBuilder<bool>(
      valueListenable: FloLaunchRoot.hubStarfield,
      builder: (context, overStarfield, _) {
        return ColoredBox(
          // Clear while the boot rocket is still flying too: an opaque ground
          // here covered the loading colours with flat black until hub exit.
          color: overStarfield ||
                  (FloLoadingRocket.hasActive &&
                      !FloLoadingRocket.departed.value)
              ? Colors.transparent
              : MobileDesign.panel,
          child: FadeTransition(
            opacity: _overlayFade,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (overStarfield)
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x990B1218),
                          Color(0x330B1218),
                          Color(0x660B1218),
                          Color(0xCC0B1218),
                        ],
                        stops: [0.0, 0.28, 0.62, 1.0],
                      ),
                    ),
                  ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'FloFile',
                                    style: TextStyle(
                                      fontFamily: MobileDesign.font,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.52,
                                      color: MobileDesign.text,
                                      height: 1.1,
                                      shadows: overStarfield
                                          ? const [
                                              Shadow(
                                                color: Color(0x99000000),
                                                blurRadius: 12,
                                              ),
                                            ]
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    dateLabel,
                                    style: TextStyle(
                                      fontFamily: MobileDesign.font,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: MobileDesign.textSecondary,
                                      shadows: overStarfield
                                          ? const [
                                              Shadow(
                                                color: Color(0x99000000),
                                                blurRadius: 10,
                                              ),
                                            ]
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // TEMP / DEV — replay boot rocket without app restart.
                            TextButton(
                              onPressed: _replayIntro,
                              style: TextButton.styleFrom(
                                foregroundColor: MobileDesign.accentBright,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                minimumSize: const Size(0, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text(
                                'Replay intro',
                                style: TextStyle(
                                  fontFamily: MobileDesign.font,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (widget.onOpenSettings != null) ...[
                              const SizedBox(width: 4),
                              Material(
                                color: overStarfield
                                    ? MobileDesign.chip.withValues(alpha: 0.92)
                                    : MobileDesign.chip,
                                borderRadius: BorderRadius.circular(10),
                                child: InkWell(
                                  onTap: widget.onOpenSettings,
                                  borderRadius: BorderRadius.circular(10),
                                  child: const SizedBox(
                                    width: 38,
                                    height: 38,
                                    child: Center(
                                      child: Icon(
                                        PhosphorIconsRegular.gearSix,
                                        size: 19,
                                        color: MobileDesign.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        Expanded(
                          // Avoid PrimaryScrollController — FloScrollBehavior's
                          // always-on thumb asserts when another route/scrollable
                          // shares the same controller (blank/error noise at boot).
                          // Center the hub block when it fits; still scroll when
                          // recent games push past the viewport.
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              return ListView(
                                primary: false,
                                padding: const EdgeInsets.only(bottom: 20),
                                children: [
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minHeight: constraints.maxHeight - 20,
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _HeroNewSession(
                                          onTap: widget.onNewCaptionSession,
                                        ),
                                        const SizedBox(height: 18),
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.baseline,
                                          textBaseline: TextBaseline.alphabetic,
                                          children: [
                                            Text(
                                              'RECENT GAMES',
                                              style: MobileDesign.textStyle(
                                                size: 10,
                                                weight: FontWeight.w600,
                                                color: MobileDesign.textMuted,
                                                letterSpacing: 1.2,
                                              ),
                                            ),
                                            const Spacer(),
                                            if (!empty)
                                              GestureDetector(
                                                onTap: () =>
                                                    unawaited(_openAll()),
                                                child: const Text(
                                                  'All',
                                                  style: TextStyle(
                                                    fontFamily:
                                                        MobileDesign.font,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                    color: MobileDesign
                                                        .accentBright,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        if (_loadingFolders)
                                          const Padding(
                                            padding: EdgeInsets.symmetric(
                                                vertical: 28),
                                            child: Center(
                                              child: SizedBox(
                                                width: 22,
                                                height: 22,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  color: MobileDesign.accent,
                                                ),
                                              ),
                                            ),
                                          )
                                        else if (empty)
                                          const _EmptyGames()
                                        else
                                          _RecentGamesList(
                                            folders: recent,
                                            today: now,
                                            onOpen: widget.onOpenGameFolder,
                                          ),
                                        const Padding(
                                          padding: EdgeInsets.symmetric(
                                              vertical: 16),
                                          child: Divider(
                                            height: 1,
                                            thickness: 1,
                                            color: MobileDesign.line2,
                                          ),
                                        ),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: _SideTile(
                                                icon: PhosphorIconsRegular
                                                    .bluetooth,
                                                title: 'Remote',
                                                subtitle: widget.remoteStatus,
                                                live: widget.remoteLive,
                                                pending: widget.remotePending,
                                                onTap: widget.onRemoteControl,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: _SideTile(
                                                icon: PhosphorIconsRegular
                                                    .paperPlaneTilt,
                                                title: 'Tag → FTP',
                                                subtitle:
                                                    'Ingest and send locked photos',
                                                onTap: widget.onTagToFtp,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HeroNewSession extends StatelessWidget {
  const _HeroNewSession({required this.onTap});

  final VoidCallback onTap;

  static const _glassTint = Color(0xFF1C3242);
  static const _iconFg = Color(0xFF9FC3D8);
  static const _subFg = Color(0xFF9FB4C2);

  @override
  Widget build(BuildContext context) {
    return FfPanel(
      color: _glassTint,
      radius: 16,
      rimColor: const Color(0xB34A7A96),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 96,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 16, 0),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: MobileDesign.accent.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color:
                            MobileDesign.accentBright.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Icon(
                      PhosphorIconsRegular.images,
                      size: 26,
                      color: _iconFg,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'New caption session',
                          style: TextStyle(
                            fontFamily: MobileDesign.font,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Pick a game, folder and start captioning',
                          style: TextStyle(
                            fontFamily: MobileDesign.font,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: _subFg,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    PhosphorIconsBold.caretRight,
                    size: 18,
                    color: _iconFg,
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

class _SideTile extends StatelessWidget {
  const _SideTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.live = false,
    this.pending = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool live;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final showDot = live || pending;
    final dotColor = live ? MobileDesign.ok : MobileDesign.gold;
    // Square tile; lock text struts so Dynamic Type can't overflow.
    return FfPanel(
      color: MobileDesign.chip,
      radius: 14,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: AspectRatio(
            aspectRatio: 1,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: MediaQuery.withNoTextScaling(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: MobileDesign.panel,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          icon,
                          size: 18,
                          color: MobileDesign.accentBright,
                        ),
                      ),
                    ),
                    const Spacer(flex: 1),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: MobileDesign.font,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        color: MobileDesign.text,
                      ),
                      strutStyle: const StrutStyle(
                        fontSize: 14,
                        height: 1,
                        forceStrutHeight: true,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showDot) ...[
                          Container(
                            margin: const EdgeInsets.only(top: 3.5),
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: MobileDesign.font,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              height: 1.2,
                              color: MobileDesign.textSecondary,
                            ),
                            strutStyle: const StrutStyle(
                              fontSize: 11,
                              height: 1.2,
                              forceStrutHeight: true,
                            ),
                          ),
                        ),
                      ],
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

class _EmptyGames extends StatelessWidget {
  const _EmptyGames();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedRRectPainter(
        color: const Color(0x24E8EEF4),
        radius: 14,
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 22),
        child: Column(
          children: [
            Icon(
              PhosphorIconsRegular.calendarBlank,
              size: 26,
              color: MobileDesign.textMuted,
            ),
            SizedBox(height: 6),
            Text(
              'No games yet',
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: MobileDesign.text,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Start a caption session and your games show up here to pick up later.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: MobileDesign.font,
                fontSize: 12,
                height: 17 / 12,
                color: MobileDesign.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  _DashedRRectPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    const dash = 4.0;
    const gap = 3.0;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = (dist + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

class _RecentGamesList extends StatelessWidget {
  const _RecentGamesList({
    required this.folders,
    required this.today,
    required this.onOpen,
  });

  final List<FloFileGameFolder> folders;
  final DateTime today;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    return FfPanel(
      color: MobileDesign.chip,
      radius: 14,
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            for (var i = 0; i < folders.length; i++) ...[
              if (i > 0)
                const Divider(
                  height: 1,
                  thickness: 1,
                  color: Color(0x12E8EEF4),
                ),
              _GameRow(
                folder: folders[i],
                today: today,
                onTap: () => onOpen(folders[i].path),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GameRow extends StatelessWidget {
  const _GameRow({
    required this.folder,
    required this.today,
    required this.onTap,
  });

  final FloFileGameFolder folder;
  final DateTime today;
  final VoidCallback onTap;

  static const _todayFg = Color(0xFF9FC3D8);

  @override
  Widget build(BuildContext context) {
    final parsed = FloFileStorage.parseGameFolderName(folder.name);
    final date = _parseStamp(parsed.dateStamp) ?? folder.modified;
    final isToday = date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;
    final month = DateFormat('MMM').format(date).toUpperCase();
    final day = '${date.day}';
    final home = parsed.homeTeam?.trim() ?? '';
    final away = parsed.awayTeam?.trim() ?? '';
    final matchup = () {
      if (home.isEmpty && away.isEmpty) return folder.name;
      if (away.isEmpty) return mlbTeamAbbreviation(home);
      if (home.isEmpty) return mlbTeamAbbreviation(away);
      return '${mlbTeamAbbreviation(away)} @ ${mlbTeamAbbreviation(home)}';
    }();
    final detail = folder.photoCount > 0
        ? '${folder.photoCount} photo${folder.photoCount == 1 ? '' : 's'}'
        : p.basename(folder.path);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 58,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 40,
                  decoration: BoxDecoration(
                    color: isToday
                        ? MobileDesign.accent.withValues(alpha: 0.18)
                        : MobileDesign.panel,
                    borderRadius: BorderRadius.circular(9),
                    border: isToday
                        ? Border.all(color: MobileDesign.accentEdge)
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        month,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 8.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.68,
                          color: isToday ? _todayFg : MobileDesign.textMuted,
                        ),
                      ),
                      Text(
                        day,
                        style: TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          height: 17 / 15,
                          color: MobileDesign.text,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              matchup,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: MobileDesign.font,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: MobileDesign.text,
                              ),
                            ),
                          ),
                          if (isToday) ...[
                            const SizedBox(width: 6),
                            Container(
                              height: 18,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 7),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color:
                                    MobileDesign.accent.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: const Text(
                                'TODAY',
                                style: TextStyle(
                                  fontFamily: MobileDesign.font,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                  color: _todayFg,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: MobileDesign.font,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: MobileDesign.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 14,
                  color: MobileDesign.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  DateTime? _parseStamp(String? stamp) {
    if (stamp == null || stamp.isEmpty) return null;
    return DateTime.tryParse(stamp);
  }
}
