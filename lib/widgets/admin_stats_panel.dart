import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/usage_analytics_service.dart';
import '../theme/ff_tokens.dart';

/// Admin → Stats: anonymous, aggregate usage for FloFile.
///
/// Built only from [UsageAnalyticsService]'s anonymous records, so it shows
/// how many installs are active and what they do in total — never who.
/// Breakdowns with fewer than [_minBucket] installs are folded into "Other"
/// so a lone Windows user (say) can't be singled out.
class AdminStatsPanel extends StatefulWidget {
  const AdminStatsPanel({super.key});

  @override
  State<AdminStatsPanel> createState() => _AdminStatsPanelState();
}

class _AdminStatsPanelState extends State<AdminStatsPanel> {
  static const _fetchDays = 70;
  static const _minBucket = 3;

  bool _loading = true;
  String? _error;
  int _rangeDays = 30;
  DateTime? _loadedAt;

  List<_Day> _days = const [];
  List<_Period> _periods = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = FirebaseFirestore.instance;
      final from = DateTime.now().toUtc().subtract(
            const Duration(days: _fetchDays),
          );
      final results = await Future.wait([
        db
            .collection(UsageAnalyticsService.daysCollection)
            .where('date',
                isGreaterThanOrEqualTo: UsageAnalyticsService.dateKey(from))
            .get(),
        // Month keys (yyyy-MM) and week keys (yyyy-MM-dd) both sort after
        // the month prefix, so one range filter fetches both kinds.
        db
            .collection(UsageAnalyticsService.periodsCollection)
            .where('period',
                isGreaterThanOrEqualTo: UsageAnalyticsService.monthKey(from))
            .get(),
      ]);
      if (!mounted) return;
      setState(() {
        _days = results[0].docs.map((d) => _Day(d.data())).toList();
        _periods = results[1].docs.map((d) => _Period(d.data())).toList();
        _loadedAt = DateTime.now();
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

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Couldn’t load stats', style: t.labelStyle),
            const SizedBox(height: 8),
            SelectableText(_error!, style: t.metaStyle),
            const SizedBox(height: 8),
            Text(
              'If this says permission-denied, deploy firestore.rules '
              '(firebase deploy --only firestore:rules).',
              style: t.metaStyle,
            ),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }

    final m = _Metrics.compute(_days, _periods, _rangeDays, _minBucket);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(t),
          const SizedBox(height: 18),
          if (_days.isEmpty)
            _card(
              t,
              title: 'No data yet',
              child: Text(
                'Counts start with the build that includes anonymous usage '
                'stats, once people confirm the privacy choice on launch.',
                style: t.metaStyle.copyWith(height: 1.4),
              ),
            )
          else ...[
            _kpiGrid(t, m),
            const SizedBox(height: 22),
            _card(
              t,
              title: 'Active installs per day',
              subtitle: 'Last $_rangeDays days (UTC). Hover a bar for totals.',
              child: _DailyChart(tokens: t, series: m.series),
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, c) {
                final cards = [
                  _card(
                    t,
                    title: 'Usage · last $_rangeDays days',
                    child: _usageList(t, m),
                  ),
                  _card(
                    t,
                    title: 'Platform',
                    subtitle: 'Installs active this month',
                    child: _bars(t, m.platformMix),
                  ),
                  _card(
                    t,
                    title: 'App version',
                    subtitle: 'Installs active this month',
                    child: _bars(t, m.versionMix),
                  ),
                  _card(
                    t,
                    title: 'Captions by sport',
                    subtitle: 'Last $_rangeDays days',
                    child: _bars(t, m.sportMix),
                  ),
                ];
                final cols = c.maxWidth > 1000 ? 4 : 2;
                final w = (c.maxWidth - 16 * (cols - 1)) / cols;
                return Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    for (final card in cards) SizedBox(width: w, child: card),
                  ],
                );
              },
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Counts are anonymous: each install uses a new random ID every '
            'day, week and month, with no account, name or email attached, so '
            'individual people can’t be identified or followed over time. '
            'Groups smaller than $_minBucket are shown as “Other”. An install '
            'is one device, so someone using a Mac and an iPhone counts twice.',
            style: t.metaStyle.copyWith(height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _header(FfTokens t) {
    final loaded = _loadedAt == null
        ? ''
        : ' Updated ${DateFormat.jm().format(_loadedAt!)}.';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Usage (anonymous)',
                style: t.labelStyle.copyWith(fontSize: 14, color: t.text),
              ),
              const SizedBox(height: 4),
              Text(
                'Signed-in installs that left “Share usage stats” on.$loaded',
                style: t.metaStyle,
              ),
            ],
          ),
        ),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 7, label: Text('7d')),
            ButtonSegment(value: 30, label: Text('30d')),
            ButtonSegment(value: 60, label: Text('60d')),
          ],
          selected: {_rangeDays},
          onSelectionChanged: (s) => setState(() => _rangeDays = s.first),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Refresh',
          onPressed: _load,
          icon: Icon(Icons.refresh, size: 18, color: t.textSecondary),
        ),
      ],
    );
  }

  Widget _kpiGrid(FfTokens t, _Metrics m) {
    final tiles = <Widget>[
      _kpi(t, 'Active today', _n(m.today), 'yesterday ${_n(m.yesterday)}'),
      _kpi(t, 'This week', _n(m.thisWeek), 'last week ${_n(m.lastWeek)}'),
      _kpi(t, 'This month', _n(m.thisMonth), 'last month ${_n(m.lastMonth)}'),
      _kpi(t, 'Avg daily active', m.avgDaily.toStringAsFixed(1),
          'last 30 days'),
      _kpi(t, 'Weekly retention', _pct(m.weeklyRetention),
          'last week’s installs also active the week before'),
      _kpi(t, 'New accounts', _n(m.newAccounts), 'last $_rangeDays days'),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth > 1000 ? 6 : 3;
        final w = (c.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [for (final tile in tiles) SizedBox(width: w, child: tile)],
        );
      },
    );
  }

  Widget _kpi(FfTokens t, String label, String value, String sub) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDecoration(t),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: t.microStyle),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontFamily: FfTokens.labelFamily,
              fontSize: 24,
              fontWeight: FontWeight.w600,
              color: t.text,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(sub,
              style: t.metaStyle, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }

  BoxDecoration _cardDecoration(FfTokens t) => BoxDecoration(
        color: t.sunken,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.divider),
      );

  Widget _card(
    FfTokens t, {
    required String title,
    String? subtitle,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(t),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.labelStyle.copyWith(color: t.text)),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle, style: t.metaStyle),
          ],
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _usageList(FfTokens t, _Metrics m) {
    final rows = <(String, String)>[
      ('Sessions', _n(m.sessions)),
      ('Captions saved', _n(m.captions)),
      ('  via verb picker', _n(m.captionsGenerated)),
      ('  freeform', _n(m.captionsFreeform)),
      ('  manual edit', _n(m.captionsManual)),
      ('Captions per active day', m.captionsPerActiveDay.toStringAsFixed(1)),
      ('FTP sends', _n(m.ftpSends)),
      (
        'FTP success rate',
        m.ftpSends + m.ftpFailures == 0 ? '—' : _pct(m.ftpSuccessRate)
      ),
    ];
    return Column(
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(child: Text(r.$1, style: t.metaStyle)),
                Text(
                  r.$2,
                  style: t.metaStyle.copyWith(
                    color: t.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Horizontal magnitude bars, one hue, label + value in text inks.
  Widget _bars(FfTokens t, List<MapEntry<String, num>> data) {
    if (data.isEmpty) return Text('No data', style: t.metaStyle);
    final total = data.fold<num>(0, (a, e) => a + e.value);
    final max = data.map((e) => e.value).reduce(math.max);
    return Column(
      children: [
        for (final e in data)
          Tooltip(
            message: '${e.key}: ${_n(e.value)} (${_pct(e.value / total)})',
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(e.key,
                            style: t.metaStyle,
                            overflow: TextOverflow.ellipsis),
                      ),
                      Text(
                        '${_n(e.value)} · ${_pct(e.value / total)}',
                        style: t.metaStyle.copyWith(color: t.text),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LayoutBuilder(
                    builder: (context, c) => Container(
                      height: 6,
                      width: math.max(2, c.maxWidth * (e.value / max)),
                      decoration: BoxDecoration(
                        color: t.accent,
                        borderRadius: BorderRadius.circular(3),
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

  static String _n(num v) => NumberFormat.decimalPattern().format(v);
  static String _pct(double v) =>
      v.isNaN || v.isInfinite ? '—' : '${(v * 100).round()}%';
}

/// Single-series bar chart with a per-bar hover tooltip.
class _DailyChart extends StatelessWidget {
  const _DailyChart({required this.tokens, required this.series});

  final FfTokens tokens;
  final List<_DayPoint> series;

  @override
  Widget build(BuildContext context) {
    final t = tokens;
    final yMax = math.max(1, series.fold<int>(0, (a, p) => math.max(a, p.active)));
    final df = DateFormat('EEE MMM d');
    return SizedBox(
      height: 170,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('$yMax', style: t.microStyle),
                Text('0', style: t.microStyle),
                const SizedBox(height: 16),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: t.divider)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final p in series)
                          Expanded(
                            child: Tooltip(
                              message: '${df.format(p.day)}\n'
                                  '${p.active} active · ${p.captions} captions'
                                  ' · ${p.ftpSends} FTP sends',
                              child: Container(
                                // Full-height hit target, bar drawn inside.
                                color: Colors.transparent,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 1),
                                alignment: Alignment.bottomCenter,
                                child: FractionallySizedBox(
                                  heightFactor: p.active == 0
                                      ? 0.0
                                      : math.max(0.02, p.active / yMax),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: t.accent,
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(4),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 12,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(DateFormat('MMM d').format(series.first.day),
                          style: t.microStyle),
                      Text(DateFormat('MMM d').format(series.last.day),
                          style: t.microStyle),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Data ────────────────────────────────────────────────────────────────────

class _Day {
  _Day(Map<String, dynamic> d)
      : date = (d['date'] as String?) ?? '',
        newAccount = d['newAccount'] == true,
        counts = {
          for (final e in d.entries)
            if (e.value is num) e.key: (e.value as num).toInt(),
        },
        sports = {
          for (final e in ((d['sports'] as Map?) ?? const {}).entries)
            if (e.value is num) e.key.toString(): (e.value as num).toInt(),
        };

  final String date;
  final bool newAccount;
  final Map<String, int> counts;
  final Map<String, int> sports;

  int c(String k) => counts[k] ?? 0;
}

class _Period {
  _Period(Map<String, dynamic> d)
      : kind = (d['kind'] as String?) ?? '',
        period = (d['period'] as String?) ?? '',
        platform = (d['platform'] as String?) ?? 'unknown',
        appVersion = (d['appVersion'] as String?) ?? 'unknown',
        returning = d['returning'] == true;

  final String kind;
  final String period;
  final String platform;
  final String appVersion;
  final bool returning;
}

class _DayPoint {
  _DayPoint(this.day, this.active, this.captions, this.ftpSends);
  final DateTime day;
  final int active;
  final int captions;
  final int ftpSends;
}

class _Metrics {
  int today = 0;
  int yesterday = 0;
  int thisWeek = 0;
  int lastWeek = 0;
  int thisMonth = 0;
  int lastMonth = 0;
  double avgDaily = 0;
  double weeklyRetention = double.nan;
  int newAccounts = 0;
  int sessions = 0;
  int captions = 0;
  int captionsGenerated = 0;
  int captionsFreeform = 0;
  int captionsManual = 0;
  int ftpSends = 0;
  int ftpFailures = 0;
  double captionsPerActiveDay = 0;
  double ftpSuccessRate = double.nan;
  List<_DayPoint> series = const [];
  List<MapEntry<String, num>> platformMix = const [];
  List<MapEntry<String, num>> versionMix = const [];
  List<MapEntry<String, num>> sportMix = const [];

  static _Metrics compute(
    List<_Day> days,
    List<_Period> periods,
    int rangeDays,
    int minBucket,
  ) {
    final m = _Metrics();
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    String dk(int ago) =>
        UsageAnalyticsService.dateKey(today.subtract(Duration(days: ago)));

    final byDate = <String, List<_Day>>{};
    for (final d in days) {
      byDate.putIfAbsent(d.date, () => []).add(d);
    }
    m.today = byDate[dk(0)]?.length ?? 0;
    m.yesterday = byDate[dk(1)]?.length ?? 0;
    var sum30 = 0;
    for (var i = 0; i < 30; i++) {
      sum30 += byDate[dk(i)]?.length ?? 0;
    }
    m.avgDaily = sum30 / 30;

    final wk = UsageAnalyticsService.weekKey(today);
    final wkPrev = UsageAnalyticsService.weekKey(
      today.subtract(const Duration(days: 7)),
    );
    final wkPrev2 = UsageAnalyticsService.weekKey(
      today.subtract(const Duration(days: 14)),
    );
    final mo = UsageAnalyticsService.monthKey(today);
    final moPrev = UsageAnalyticsService.monthKey(
      DateTime.utc(today.year, today.month, 1)
          .subtract(const Duration(days: 1)),
    );
    List<_Period> of(String kind, String key) =>
        periods.where((p) => p.kind == kind && p.period == key).toList();
    final thisMonthPeriods = of('month', mo);
    final lastWeekPeriods = of('week', wkPrev);
    final prev2Count = of('week', wkPrev2).length;
    m.thisWeek = of('week', wk).length;
    m.lastWeek = lastWeekPeriods.length;
    m.thisMonth = thisMonthPeriods.length;
    m.lastMonth = of('month', moPrev).length;
    if (prev2Count > 0) {
      m.weeklyRetention =
          lastWeekPeriods.where((p) => p.returning).length / prev2Count;
    }

    final series = <_DayPoint>[];
    for (var i = rangeDays - 1; i >= 0; i--) {
      final list = byDate[dk(i)] ?? const <_Day>[];
      series.add(_DayPoint(
        today.subtract(Duration(days: i)),
        list.length,
        list.fold(0, (a, d) => a + d.c('captions')),
        list.fold(0, (a, d) => a + d.c('ftpSends')),
      ));
    }
    m.series = series;

    final lo = dk(rangeDays - 1);
    final sport = <String, num>{};
    var activeDays = 0;
    for (final d in days) {
      if (d.date.compareTo(lo) < 0) continue;
      activeDays++;
      if (d.newAccount) m.newAccounts++;
      m.sessions += d.c('sessions');
      m.captions += d.c('captions');
      m.captionsGenerated += d.c('captions_generated');
      m.captionsFreeform += d.c('captions_freeform');
      m.captionsManual += d.c('captions_manual');
      m.ftpSends += d.c('ftpSends');
      m.ftpFailures += d.c('ftpFailures');
      d.sports.forEach((s, v) {
        final label = s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
        sport[label] = (sport[label] ?? 0) + v;
      });
    }
    if (activeDays > 0) m.captionsPerActiveDay = m.captions / activeDays;
    final ftpTotal = m.ftpSends + m.ftpFailures;
    if (ftpTotal > 0) m.ftpSuccessRate = m.ftpSends / ftpTotal;

    final platforms = <String, num>{};
    final versions = <String, num>{};
    for (final p in thisMonthPeriods) {
      final pl = _platformLabel(p.platform);
      platforms[pl] = (platforms[pl] ?? 0) + 1;
      versions[p.appVersion] = (versions[p.appVersion] ?? 0) + 1;
    }
    m.platformMix = _kAnon(platforms, minBucket);
    m.versionMix = _kAnon(versions, minBucket);
    // Caption totals aren't installs; still fold tiny sports together so a
    // one-off sport doesn't point at the one person who shoots it.
    m.sportMix = _kAnon(sport, minBucket, maxBuckets: 8);
    return m;
  }

  /// Sorts desc and folds buckets under [min] (and past [maxBuckets]) into
  /// "Other". If "Other" itself would be under [min] it is still shown, but
  /// only alongside at least one real bucket.
  static List<MapEntry<String, num>> _kAnon(
    Map<String, num> src,
    int min, {
    int maxBuckets = 6,
  }) {
    final sorted = src.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final keep = <MapEntry<String, num>>[];
    num other = 0;
    for (final e in sorted) {
      if (e.value >= min && keep.length < maxBuckets) {
        keep.add(e);
      } else {
        other += e.value;
      }
    }
    if (other > 0) keep.add(MapEntry('Other', other));
    return keep;
  }

  static String _platformLabel(String p) => switch (p) {
        'macos' => 'macOS',
        'ios' => 'iOS',
        'windows' => 'Windows',
        'android' => 'Android',
        'linux' => 'Linux',
        _ => p,
      };
}
