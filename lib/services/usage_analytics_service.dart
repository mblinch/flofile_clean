import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'preferences_service.dart';

/// Anonymous, aggregate-only product analytics.
///
/// Answers "are people using FloFile?" without ever being able to answer
/// "how much is *this person* working?":
///
///  * No uid, email, name, device id or IP is stored — `firestore.rules`
///    rejects any write containing fields outside a fixed allow-list.
///  * Each install makes up a **random ID per day**, another **per week** and
///    another **per month**, kept only on this device. They are not derived
///    from the account and are never linked to each other, so the team can
///    count active installs per day / week / month but can't follow one
///    install from day to day or connect it to a person.
///
/// Collections (admin `list`; anyone signed in may `get`/`delete` a doc whose
/// random id they hold, which is how "Your usage data" works):
///  * `usage_days/{date}_{dayId}` — that day's counts.
///  * `usage_periods/{week|month}_{period}_{periodId}` — "this install was
///    active this week/month", plus whether it was also active the previous
///    one (computed on-device) for retention.
///
/// Counts are buffered and written with `FieldValue.increment` every couple
/// of minutes and when the app backgrounds. Sessions use the standard
/// 30-minute inactivity timeout. Only collected for signed-in users who left
/// "Share usage stats" on in the first-launch privacy choice.
class UsageAnalyticsService with WidgetsBindingObserver {
  UsageAnalyticsService._();

  static final UsageAnalyticsService instance = UsageAnalyticsService._();

  static const String daysCollection = 'usage_days';
  static const String periodsCollection = 'usage_periods';

  static const Duration sessionTimeout = Duration(minutes: 30);
  static const Duration _flushInterval = Duration(minutes: 2);

  /// Local-only map of period key (`d:2026-12-09`, `w:2026-12-07`,
  /// `m:2026-12`) → random id. Pruned to ~90 days.
  static const String _idsPrefKey = 'usage_anon_ids_v1';

  bool _observerAdded = false;
  bool _active = false;
  DateTime? _lastActivity;
  Timer? _flushTimer;
  bool _flushing = false;
  String? _appVersion;
  User? _user;

  /// date → field → increment.
  final Map<String, Map<String, num>> _pending = {};

  /// date → sport → caption count.
  final Map<String, Map<String, num>> _pendingSports = {};

  /// Period doc ids already written this run (avoid rewriting each flush).
  final Set<String> _periodsWritten = {};

  static bool get _firebaseReady => Firebase.apps.isNotEmpty;

  // ── Keys ────────────────────────────────────────────────────────────────

  static String dateKey(DateTime t) {
    final u = t.toUtc();
    return '${u.year}-${_2(u.month)}-${_2(u.day)}';
  }

  /// Week key = the UTC Monday that starts the week, `yyyy-MM-dd`.
  static String weekKey(DateTime t) {
    final u = t.toUtc();
    final day = DateTime.utc(u.year, u.month, u.day);
    return dateKey(day.subtract(Duration(days: day.weekday - 1)));
  }

  static String monthKey(DateTime t) {
    final u = t.toUtc();
    return '${u.year}-${_2(u.month)}';
  }

  static String _2(int n) => n.toString().padLeft(2, '0');

  static String get platformWire {
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    if (Platform.isLinux) return 'linux';
    return 'other';
  }

  static String _randomId() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static Future<Map<String, String>> _loadIds() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_idsPrefKey);
    if (raw == null) return {};
    try {
      return Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveIds(Map<String, String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_idsPrefKey, jsonEncode(ids));
  }

  /// Random id for a period, created on first use. Prunes old entries.
  static Future<String> _idFor(String key) async {
    final ids = await _loadIds();
    final existing = ids[key];
    if (existing != null) return existing;
    final id = _randomId();
    ids[key] = id;
    final old = DateTime.now().subtract(const Duration(days: 90));
    final cutoffDay = dateKey(old);
    final cutoffMonth = monthKey(old);
    ids.removeWhere((k, _) {
      final v = k.substring(2);
      return k.startsWith('m:')
          ? v.compareTo(cutoffMonth) < 0
          : v.compareTo(cutoffDay) < 0;
    });
    await _saveIds(ids);
    return id;
  }

  /// Firestore docs written from this device (newest first), so the user can
  /// view or delete exactly their own anonymous records.
  static Future<List<DocumentReference<Map<String, dynamic>>>>
      myDocRefs() async {
    final db = FirebaseFirestore.instance;
    final ids = await _loadIds();
    final keys = ids.keys.toList()
      ..sort((a, b) => b.substring(2).compareTo(a.substring(2)));
    return [
      for (final k in keys)
        if (k.startsWith('d:'))
          db.collection(daysCollection).doc('${k.substring(2)}_${ids[k]}')
        else
          db.collection(periodsCollection).doc(
                '${k.startsWith('w:') ? 'week' : 'month'}_'
                '${k.substring(2)}_${ids[k]}',
              ),
    ];
  }

  /// Forget local ids (after the user deletes their data), so future records
  /// can't be tied to the deleted ones either.
  static Future<void> forgetLocalIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_idsPrefKey);
    instance._periodsWritten.clear();
  }

  // ── Lifecycle ───────────────────────────────────────────────────────────

  /// Call when a user is signed in. Safe to call repeatedly.
  Future<void> start(User user) async {
    if (!_firebaseReady) return;
    _user = user;
    if (!await _enabled()) return;
    _active = true;
    if (!_observerAdded) {
      WidgetsBinding.instance.addObserver(this);
      _observerAdded = true;
    }
    if (_appVersion == null) {
      try {
        _appVersion = (await PackageInfo.fromPlatform()).version;
      } catch (_) {}
    }
    _touch();
    await flush();
  }

  /// Flush and stop (sign-out or opt-out).
  Future<void> stop() async {
    await flush();
    _active = false;
    _user = null;
    _lastActivity = null;
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  /// A caption write succeeded on [count] frames.
  /// [mode] is `generated` (verb picker), `freeform`, or `manual`.
  void recordCaptionsSaved({
    required int count,
    required String mode,
    String? sport,
  }) {
    if (count <= 0 || !_active) return;
    final day = _touch();
    _inc(day, 'captions', count);
    _inc(day, 'captions_$mode', count);
    final s = sport?.trim().toLowerCase();
    if (s != null && RegExp(r'^[a-z]{2,20}$').hasMatch(s)) {
      final m = _pendingSports.putIfAbsent(day, () => {});
      m[s] = (m[s] ?? 0) + count;
    }
  }

  /// One FTP upload finished (not counting user cancels).
  void recordFtpUpload({required bool success}) {
    if (!_active) return;
    final day = _touch();
    _inc(day, success ? 'ftpSends' : 'ftpFailures', 1);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_active) return;
    switch (state) {
      case AppLifecycleState.resumed:
        _touch();
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        unawaited(flush());
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  String _touch() {
    final now = DateTime.now();
    final day = dateKey(now);
    final last = _lastActivity;
    if (last == null ||
        now.difference(last) > sessionTimeout ||
        dateKey(last) != day) {
      _inc(day, 'sessions', 1);
    } else {
      _pending.putIfAbsent(day, () => {});
    }
    _lastActivity = now;
    _scheduleFlush();
    return day;
  }

  void _scheduleFlush() {
    _flushTimer ??= Timer(_flushInterval, () {
      _flushTimer = null;
      unawaited(flush());
    });
  }

  void _inc(String day, String field, num by) {
    final m = _pending.putIfAbsent(day, () => {});
    m[field] = (m[field] ?? 0) + by;
  }

  Future<bool> _enabled() async {
    try {
      final prefs = await PreferencesService.getInstance();
      if (!await prefs.getPrivacyChoiceConfirmed()) return false;
      return await prefs.getShareUsageStats();
    } catch (_) {
      return false;
    }
  }

  // ── Writes ──────────────────────────────────────────────────────────────

  Future<void> flush() async {
    if (_flushing || !_firebaseReady) return;
    if (FirebaseAuth.instance.currentUser == null) return;
    if (_pending.isEmpty && _pendingSports.isEmpty) return;
    if (!await _enabled()) {
      _pending.clear();
      _pendingSports.clear();
      return;
    }

    _flushing = true;
    final pending = Map<String, Map<String, num>>.from(_pending);
    final sports = Map<String, Map<String, num>>.from(_pendingSports);
    _pending.clear();
    _pendingSports.clear();
    final newlyWritten = <String>[];
    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      final platform = platformWire;
      final version = _appVersion ?? 'unknown';
      final created = _user?.metadata.creationTime;

      final days = {...pending.keys, ...sports.keys}.toList()..sort();
      for (final day in days) {
        final dayId = await _idFor('d:$day');
        final data = <String, dynamic>{
          'date': day,
          'platform': platform,
          'appVersion': version,
          // Account created that UTC day → counts toward "new accounts".
          'newAccount': created != null && dateKey(created) == day,
        };
        (pending[day] ?? const <String, num>{}).forEach((k, v) {
          data[k] = FieldValue.increment(v);
        });
        final daySports = sports[day];
        if (daySports != null && daySports.isNotEmpty) {
          data['sports'] = {
            for (final e in daySports.entries)
              e.key: FieldValue.increment(e.value),
          };
        }
        batch.set(
          db.collection(daysCollection).doc('${day}_$dayId'),
          data,
          SetOptions(merge: true),
        );

        // Week + month presence, once each per run.
        final dt = DateTime.parse('${day}T00:00:00Z');
        final prevWeek = weekKey(dt.subtract(const Duration(days: 7)));
        final prevMonth = monthKey(
          DateTime.utc(dt.year, dt.month, 1).subtract(const Duration(days: 1)),
        );
        final ids = await _loadIds();
        for (final (kind, key, prevKey) in [
          ('week', weekKey(dt), prevWeek),
          ('month', monthKey(dt), prevMonth),
        ]) {
          final prefix = kind == 'week' ? 'w:' : 'm:';
          final id = await _idFor('$prefix$key');
          final docId = '${kind}_${key}_$id';
          if (_periodsWritten.contains(docId)) continue;
          batch.set(
            db.collection(periodsCollection).doc(docId),
            {
              'kind': kind,
              'period': key,
              'platform': platform,
              'appVersion': version,
              // Was this install also active in the previous period? Known
              // only on-device; gives retention without linking records.
              'returning': ids.containsKey('$prefix$prevKey'),
            },
            SetOptions(merge: true),
          );
          newlyWritten.add(docId);
        }
      }
      await batch.commit();
      _periodsWritten.addAll(newlyWritten);
    } catch (e) {
      debugPrint('[UsageAnalytics] flush failed, will retry: $e');
      pending.forEach((day, m) => m.forEach((k, v) => _inc(day, k, v)));
      sports.forEach((day, m) {
        final target = _pendingSports.putIfAbsent(day, () => {});
        m.forEach((k, v) => target[k] = (target[k] ?? 0) + v);
      });
      _scheduleFlush();
    } finally {
      _flushing = false;
    }
  }
}
