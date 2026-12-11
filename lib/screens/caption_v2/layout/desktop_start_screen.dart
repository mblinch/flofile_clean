import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/flofile_storage_service.dart';
import '../../../services/preferences_service.dart';
import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/flo_boot_splash.dart';
import '../../../widgets/flo_loading_rocket.dart';
import '../data/team_abbrev.dart';
import 'caption_v2_startup_screen.dart';

/// Desktop open hub — past games first, New session secondary.
///
/// Fades in over [FloLaunchRoot]'s starfield the same way as the phone hub.
class DesktopStartScreen extends StatefulWidget {
  const DesktopStartScreen({
    super.key,
    required this.onNewSession,
    required this.onOpenSession,
    this.onTagToFtp,
  });

  final VoidCallback onNewSession;

  /// Ingest locked photos into a chosen folder and FTP them (no session).
  final VoidCallback? onTagToFtp;
  final ValueChanged<CaptionV2StartupResult> onOpenSession;

  @override
  State<DesktopStartScreen> createState() => _DesktopStartScreenState();
}

class _DesktopStartScreenState extends State<DesktopStartScreen>
    with SingleTickerProviderStateMixin {
  List<_HubGameRow>? _rows;
  bool _loading = true;
  String? _openingPath;

  late final AnimationController _overlayFade;
  bool _exitScheduled = false;

  @override
  void initState() {
    super.initState();
    FloLoadingRocket.hubMounted++;
    _overlayFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    FloLoadingRocket.departed.addListener(_onDepartedChanged);
    FloLaunchRoot.replaying.addListener(_onReplayingChanged);
    unawaited(_load());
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
      // Hero already gone (returning to hub / auth race) — solid hub immediately.
      FloLaunchRoot.playHubExit();
      _revealOverlay(immediate: true);
    } else {
      final cruise = FloLaunchRoot.hubCruiseDelay();
      Future<void>.delayed(cruise, () {
        if (!mounted) return;
        FloLaunchRoot.playHubExit();
        _revealOverlay();
      });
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

  @override
  void dispose() {
    FloLoadingRocket.hubMounted--;
    FloLoadingRocket.departed.removeListener(_onDepartedChanged);
    FloLaunchRoot.replaying.removeListener(_onReplayingChanged);
    _overlayFade.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final rows = await loadPastGameRows();
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _loading = false;
    });
  }

  Future<void> _openRow(_HubGameRow row) async {
    if (_openingPath != null) return;
    setState(() => _openingPath = row.folderPath);
    final result = await _startupResultFor(row);
    if (!mounted) return;
    widget.onOpenSession(result);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final empty = !_loading && (rows == null || rows.isEmpty);
    final now = DateTime.now();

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
              : FfTokens.sessionBg,
          child: FadeTransition(
            opacity: _overlayFade,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (overStarfield && !ffLightMode.value)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          ffAdapt(const Color(0x990B1218)),
                          ffAdapt(const Color(0x330B1218)),
                          ffAdapt(const Color(0x660B1218)),
                          ffAdapt(const Color(0xCC0B1218)),
                        ],
                        stops: [0.0, 0.28, 0.62, 1.0],
                      ),
                    ),
                  ),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(32, 36, 32, 28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'FloFile',
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              color: FfTokens.sessionTx,
                              letterSpacing: -0.4,
                              shadows: overStarfield && !ffLightMode.value
                                  ? [
                                      Shadow(
                                        color: ffAdapt(const Color(0x99000000)),
                                        blurRadius: 14,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Open a past game or start a new caption session.',
                            style: TextStyle(
                              fontFamily: FfTokens.fontFamily,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: FfTokens.sessionT2,
                              shadows: overStarfield && !ffLightMode.value
                                  ? [
                                      Shadow(
                                        color: ffAdapt(const Color(0x99000000)),
                                        blurRadius: 10,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(height: 22),
                          _NewSessionCard(onTap: widget.onNewSession),
                          if (widget.onTagToFtp != null) ...[
                            const SizedBox(height: 10),
                            _TagToFtpCard(onTap: widget.onTagToFtp!),
                          ],
                          const SizedBox(height: 28),
                          Row(
                            children: [
                              Text(
                                'PAST GAMES',
                                style: TextStyle(
                                  fontFamily: FfTokens.fontFamily,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                  color: FfTokens.sessionT3,
                                ),
                              ),
                              const Spacer(),
                              if (!_loading && !empty)
                                TextButton(
                                  onPressed: () => unawaited(_load()),
                                  style: TextButton.styleFrom(
                                    foregroundColor: FfTokens.accentHover,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text(
                                    'Refresh',
                                    style: TextStyle(
                                      fontFamily: FfTokens.fontFamily,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Expanded(
                            child: _loading
                                ? Center(
                                    child: SizedBox(
                                      width: 26,
                                      height: 26,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: FfTokens.sessionOn,
                                      ),
                                    ),
                                  )
                                : empty
                                    ? const _EmptyPastGames()
                                    : _PastGamesList(
                                        rows: rows!,
                                        today: now,
                                        openingPath: _openingPath,
                                        onOpen: (row) =>
                                            unawaited(_openRow(row)),
                                      ),
                          ),
                        ],
                      ),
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

class _HubGameRow {
  const _HubGameRow({
    required this.folderPath,
    required this.sport,
    required this.homeTeam,
    required this.awayTeam,
    required this.openedAt,
    required this.photoCount,
    required this.fromFolderName,
    this.folderDateStamp,
  });

  final String folderPath;
  final String sport;
  final String homeTeam;
  final String awayTeam;
  final DateTime openedAt;
  final int photoCount;
  final bool fromFolderName;
  final String? folderDateStamp;
}

class _NewSessionCard extends StatelessWidget {
  const _NewSessionCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FfPanel(
      color: ffAdapt(const Color(0xFF1C3242)),
      radius: 14,
      rimColor: ffAdapt(const Color(0xB34A7A96)),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 88,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  _NewSessionIcon(),
                  SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'New caption session',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: ffAdapt(Colors.white),
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Pick a game, folder, and start captioning',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: ffAdapt(const Color(0xFF9FB4C2)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    PhosphorIconsBold.caretRight,
                    size: 18,
                    color: ffAdapt(const Color(0xFF9FC3D8)),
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

class _TagToFtpCard extends StatelessWidget {
  const _TagToFtpCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FfPanel(
      color: ffAdapt(const Color(0xFF15242E)),
      radius: 14,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 64,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: FfTokens.sessionOn.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      PhosphorIconsRegular.paperPlaneTilt,
                      size: 19,
                      color: ffAdapt(const Color(0xFF9FC3D8)),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tag → FTP',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: ffAdapt(Colors.white),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Ingest locked photos from a card and FTP them',
                          style: TextStyle(
                            fontFamily: FfTokens.fontFamily,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: ffAdapt(const Color(0xFF9FB4C2)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    PhosphorIconsBold.caretRight,
                    size: 16,
                    color: ffAdapt(const Color(0xFF9FC3D8)),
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

class _NewSessionIcon extends StatelessWidget {
  const _NewSessionIcon();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: FfTokens.sessionOn.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: FfTokens.accentHover.withValues(alpha: 0.45),
        ),
      ),
      child: Icon(
        PhosphorIconsRegular.images,
        size: 24,
        color: ffAdapt(const Color(0xFF9FC3D8)),
      ),
    );
  }
}

class _EmptyPastGames extends StatelessWidget {
  const _EmptyPastGames();

  @override
  Widget build(BuildContext context) {
    return FfPanel(
      color: FfTokens.sessionPanel,
      radius: 14,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 28, vertical: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              PhosphorIconsRegular.calendarBlank,
              size: 30,
              color: FfTokens.sessionT3,
            ),
            SizedBox(height: 10),
            Text(
              'No past games yet',
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: FfTokens.sessionTx,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'After you caption a game, it shows up here so you can open it again with one click.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: FfTokens.fontFamily,
                fontSize: 13,
                height: 1.35,
                color: FfTokens.sessionT2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PastGamesList extends StatelessWidget {
  const _PastGamesList({
    required this.rows,
    required this.today,
    required this.openingPath,
    required this.onOpen,
  });

  final List<_HubGameRow> rows;
  final DateTime today;
  final String? openingPath;
  final ValueChanged<_HubGameRow> onOpen;

  @override
  Widget build(BuildContext context) {
    return FfPanel(
      color: FfTokens.sessionPanel,
      radius: 14,
      child: Material(
        color: Colors.transparent,
        child: ListView.separated(
          itemCount: rows.length,
          separatorBuilder: (_, __) => Divider(
            height: 1,
            thickness: 1,
            color: FfTokens.sessionLn,
          ),
          itemBuilder: (context, index) {
            final row = rows[index];
            return _GameRowTile(
              row: row,
              today: today,
              opening: openingPath == row.folderPath,
              onTap: () => onOpen(row),
            );
          },
        ),
      ),
    );
  }
}

class _GameRowTile extends StatelessWidget {
  const _GameRowTile({
    required this.row,
    required this.today,
    required this.opening,
    required this.onTap,
  });

  final _HubGameRow row;
  final DateTime today;
  final bool opening;
  final VoidCallback onTap;

  static Color get _todayFg => ffAdapt(const Color(0xFF9FC3D8));

  @override
  Widget build(BuildContext context) {
    final stamp = row.folderDateStamp;
    final date =
        (stamp != null ? DateTime.tryParse(stamp) : null) ?? row.openedAt;
    final isToday = date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;
    final month = DateFormat('MMM').format(date).toUpperCase();
    final day = '${date.day}';
    final home = row.homeTeam.trim();
    final away = row.awayTeam.trim();
    final matchup = () {
      if (home.isEmpty && away.isEmpty) {
        return p.basename(row.folderPath);
      }
      if (away.isEmpty) return mlbTeamAbbreviation(home);
      if (home.isEmpty) return mlbTeamAbbreviation(away);
      return '${mlbTeamAbbreviation(away)} @ ${mlbTeamAbbreviation(home)}';
    }();
    final detailParts = <String>[];
    if (row.photoCount > 0) {
      detailParts.add(
        '${row.photoCount} photo${row.photoCount == 1 ? '' : 's'}',
      );
    }
    if (row.sport.trim().isNotEmpty) {
      detailParts.add(_sportLabel(row.sport));
    }
    detailParts.add(p.basename(row.folderPath));
    final detail = detailParts.join(' · ');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: opening ? null : onTap,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 44,
                  decoration: BoxDecoration(
                    color: isToday
                        ? FfTokens.sessionOn.withValues(alpha: 0.18)
                        : FfTokens.nocturneSf,
                    borderRadius: BorderRadius.circular(10),
                    border: isToday
                        ? Border.all(color: FfTokens.nocturneAccentEdge)
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        month,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                          color: isToday ? _todayFg : FfTokens.sessionT3,
                        ),
                      ),
                      Text(
                        day,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          height: 18 / 16,
                          color: FfTokens.sessionTx,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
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
                              style: TextStyle(
                                fontFamily: FfTokens.fontFamily,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: FfTokens.sessionTx,
                              ),
                            ),
                          ),
                          if (isToday) ...[
                            const SizedBox(width: 8),
                            Container(
                              height: 18,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 7),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color:
                                    FfTokens.sessionOn.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                'TODAY',
                                style: TextStyle(
                                  fontFamily: FfTokens.fontFamily,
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
                      const SizedBox(height: 3),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: FfTokens.fontFamily,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: FfTokens.sessionT2,
                        ),
                      ),
                    ],
                  ),
                ),
                if (opening)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: FfTokens.sessionOn,
                    ),
                  )
                else
                  Icon(
                    PhosphorIconsRegular.caretRight,
                    size: 16,
                    color: FfTokens.sessionT3,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _sportLabel(String sport) {
    final s = sport.trim().toLowerCase();
    if (s.isEmpty) return '';
    return s[0].toUpperCase() + s.substring(1);
  }
}

/// Past games for the welcome screen and the New Session pop-up: games
/// FloFile remembers, plus FloFile/games folders, newest first.
Future<List<_HubGameRow>> loadPastGameRows() async {
  try {
    final prefs = await PreferencesService.getInstance();
    final remembered = await prefs.getRecentGameSessions();
    final rows = <_HubGameRow>[];
    final seen = <String>{};

    for (final session in remembered) {
      final path = p.normalize(session.folderPath.trim());
      if (path.isEmpty || !seen.add(path)) continue;
      final exists = await Directory(path).exists();
      if (!exists) {
        unawaited(prefs.removeRecentGameSession(path));
        continue;
      }
      final count =
          session.photoCount ?? await FloFileStorage.countImagesInFolder(path);
      rows.add(
        _HubGameRow(
          folderPath: path,
          sport: session.sport,
          homeTeam: session.homeTeam,
          awayTeam: session.awayTeam,
          openedAt: session.openedAt,
          photoCount: count,
          fromFolderName: false,
        ),
      );
    }

    // Also surface FloFile/games folders that aren't already remembered.
    try {
      final flo = await FloFileStorage.listGameFolders();
      for (final folder in flo) {
        final path = p.normalize(folder.path);
        if (path.isEmpty || !seen.add(path)) continue;
        final parsed = FloFileStorage.parseGameFolderName(folder.name);
        rows.add(
          _HubGameRow(
            folderPath: path,
            sport: '',
            homeTeam: parsed.homeTeam?.trim() ?? '',
            awayTeam: parsed.awayTeam?.trim() ?? '',
            openedAt: folder.modified,
            photoCount: folder.photoCount,
            fromFolderName: true,
            folderDateStamp: parsed.dateStamp,
          ),
        );
      }
    } catch (_) {}

    rows.sort((a, b) => b.openedAt.compareTo(a.openedAt));
    return rows;
  } catch (_) {
    return const [];
  }
}

Future<CaptionV2StartupResult> _startupResultFor(_HubGameRow row) async {
  final prefs = await PreferencesService.getInstance();
  var sport = row.sport.trim();
  if (sport.isEmpty) {
    sport = (await prefs.getCurrentSport()).trim();
    if (sport.isEmpty) sport = 'hockey';
  }

  var home = row.homeTeam.trim();
  var away = row.awayTeam.trim();
  if (home.isEmpty && away.isEmpty) {
    final parsed =
        FloFileStorage.parseGameFolderName(p.basename(row.folderPath));
    home = parsed.homeTeam?.trim() ?? '';
    away = parsed.awayTeam?.trim() ?? '';
  }
  // Assignment folders (non-FloFile names) often have no matchup in the
  // path; fall back to the last teams used for this sport so rosters load.
  if (home.isEmpty && away.isEmpty) {
    final last = await prefs.getStartupLastTeams(sport: sport);
    home = last.key?.trim() ?? '';
    away = last.value?.trim() ?? '';
  }
  return CaptionV2StartupResult(
    sport: sport,
    folderPath: row.folderPath,
    homeTeam: home,
    awayTeam: away,
    singleTeamMode: home.isNotEmpty && away.isEmpty,
    homeWearsDark: defaultHomeWearsDark(sport),
  );
}

/// Past games in a glass pop-up (New Session). Picking one closes the
/// pop-up and calls [onOpen].
Future<void> showPastGamesDialog(
  BuildContext context, {
  required ValueChanged<CaptionV2StartupResult> onOpen,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (ctx) => _PastGamesDialog(onOpen: onOpen),
  );
}

class _PastGamesDialog extends StatefulWidget {
  const _PastGamesDialog({required this.onOpen});

  final ValueChanged<CaptionV2StartupResult> onOpen;

  @override
  State<_PastGamesDialog> createState() => _PastGamesDialogState();
}

class _PastGamesDialogState extends State<_PastGamesDialog> {
  List<_HubGameRow>? _rows;
  String? _openingPath;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final rows = await loadPastGameRows();
    if (mounted) setState(() => _rows = rows);
  }

  Future<void> _open(_HubGameRow row) async {
    if (_openingPath != null) return;
    setState(() => _openingPath = row.folderPath);
    final result = await _startupResultFor(row);
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onOpen(result);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final size = MediaQuery.sizeOf(context);
    return Center(
      child: SizedBox(
        width: math.min(560.0, size.width - 64),
        height: math.min(560.0, size.height - 96),
        child: Material(
          type: MaterialType.transparency,
          child: FfPanel(
            color: ffAdapt(const Color(0xFF0C0F12)),
            radius: FfTokens.radiusCard,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 44,
                  padding: const EdgeInsets.fromLTRB(16, 0, 6, 0),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: FfTokens.sessionLn),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        'PAST GAMES',
                        style: FfTokens.railLabel.copyWith(
                          color: FfTokens.sessionTx.withValues(alpha: 0.78),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: PhosphorIcon(
                          PhosphorIconsRegular.x,
                          size: 16,
                          color: FfTokens.sessionT3,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: rows == null
                        ? Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: FfTokens.sessionOn,
                              ),
                            ),
                          )
                        : rows.isEmpty
                            ? const _EmptyPastGames()
                            : _PastGamesList(
                                rows: rows,
                                today: DateTime.now(),
                                openingPath: _openingPath,
                                onOpen: (row) => unawaited(_open(row)),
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
