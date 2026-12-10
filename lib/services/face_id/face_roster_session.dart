// Admin test: a temporary face ID for one edit session.
//
// Headshots are downloaded into memory, turned into face codes on the Mac,
// and the image bytes are dropped. Codes live only in [FaceRosterSession.current]
// — never written to disk — and are forgotten on [FaceRosterSession.clear],
// when the session's rosters change, or when the app quits.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../admin_service.dart';
import '../mlb_api_service.dart';
import '../nhl_api_service.dart';
import 'face_id_channel.dart';

class FaceRosterEntry {
  FaceRosterEntry({required this.player, required this.isHome});

  final Player player;
  final bool isHome;
  String? headshotUrl;
  FaceEmbedding? face;
  String? problem;

  bool get ready => face != null;
}

class FaceMatch {
  const FaceMatch({
    required this.face,
    required this.entry,
    required this.score,
    required this.margin,
  });

  final FaceEmbedding face;

  /// Closest roster face.
  final FaceRosterEntry entry;

  /// Similarity to [entry], -1–1.
  final double score;

  /// How far [entry] beat the next-closest player. Bigger is surer.
  final double margin;
}

/// A face match counts as sure when it beats the next player by this much.
/// Tuned on a captioned Leafs game: below it, matches were near chance.
const double kFaceConfidentMargin = 0.08;

/// How likely [match] is the photo's subject among [all] faces in the frame:
/// sharpness first (Vision capture quality), then size and closeness to the
/// centre. Tuned on a captioned Leafs game (anthem line-ups and benches),
/// where the sharpest face was the captioned player far more often than the
/// most recognisable one.
double faceSubjectScore(FaceMatch match, List<FaceMatch> all) {
  final f = match.face;
  var maxW = 0.0;
  for (final m in all) {
    if (m.face.width > maxW) maxW = m.face.width;
  }
  final size = maxW <= 0 ? 0.0 : f.width / maxW;
  final cx = f.x + f.width / 2;
  final cy = f.y + f.height / 2;
  final dx = cx - 0.5, dy = cy - 0.55;
  final dist = math.sqrt(dx * dx + dy * dy);
  final centre = 1 - (dist / 0.6).clamp(0.0, 1.0);
  final quality = (f.quality ?? 0).clamp(0.0, 1.0);
  return 2 * quality + 0.5 * size + 0.5 * centre;
}

/// The face most likely to be the subject, or null when there are none.
FaceMatch? pickSubjectFace(List<FaceMatch> all) {
  if (all.isEmpty) return null;
  FaceMatch? best;
  var bestScore = double.negativeInfinity;
  for (final m in all) {
    final s = faceSubjectScore(m, all);
    if (s > bestScore) {
      bestScore = s;
      best = m;
    }
  }
  return best;
}

class FaceRosterSession {
  FaceRosterSession._(this.signature, this.entries);

  final String signature;
  final List<FaceRosterEntry> entries;

  static FaceRosterSession? _current;

  static FaceRosterSession? get current =>
      AdminService.isActuallyAdminSync() ? _current : null;

  /// Forget every face code.
  static void clear() => _current = null;

  /// A key for the loaded rosters, so a roster change drops stale faces.
  static String signatureFor({
    required String sport,
    required List<Player> home,
    required List<Player> away,
  }) =>
      [
        sport.toLowerCase(),
        for (final p in home) 'h:${p.playerId ?? p.fullName}',
        for (final p in away) 'a:${p.playerId ?? p.fullName}',
      ].join('|');

  int get readyCount => entries.where((e) => e.ready).length;

  /// Downloads headshots and codes each face.
  ///
  /// Headshots come from the league (NHL, MLB) when players carry league
  /// ids; [homePageUrl] / [awayPageUrl] (a team roster web page) override
  /// that, or fill in for other leagues.
  static Future<FaceRosterSession> build({
    required String sport,
    required String homeTeam,
    required String awayTeam,
    required List<Player> homeRoster,
    required List<Player> awayRoster,
    String? homePageUrl,
    String? awayPageUrl,
    void Function(int done, int total)? onProgress,
    bool Function()? shouldContinue,
  }) async {
    if (!AdminService.isActuallyAdminSync()) {
      throw StateError('Face ID is an admin-only test.');
    }
    clear();
    final entries = [
      for (final p in homeRoster) FaceRosterEntry(player: p, isHome: true),
      for (final p in awayRoster) FaceRosterEntry(player: p, isHome: false),
    ];

    await _resolveHeadshots(
      sport: sport,
      team: homeTeam,
      pageUrl: homePageUrl,
      entries: entries.where((e) => e.isHome).toList(),
    );
    await _resolveHeadshots(
      sport: sport,
      team: awayTeam,
      pageUrl: awayPageUrl,
      entries: entries.where((e) => !e.isHome).toList(),
    );

    var done = 0;
    onProgress?.call(0, entries.length);
    final queue = [...entries];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (shouldContinue != null && !shouldContinue()) return;
        final entry = queue.removeAt(0);
        await _codeHeadshot(entry);
        done++;
        onProgress?.call(done, entries.length);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);

    final session = FaceRosterSession._(
      signatureFor(sport: sport, home: homeRoster, away: awayRoster),
      entries,
    );
    _current = session;
    return session;
  }

  /// Best roster match for each face, surest first. Use [pickSubjectFace]
  /// to choose the photo's subject among them.
  List<FaceMatch> match(List<FaceEmbedding> faces) {
    final ready = entries.where((e) => e.ready).toList();
    if (ready.isEmpty) return const [];
    final out = <FaceMatch>[];
    for (final face in faces) {
      FaceRosterEntry? best;
      var bestScore = -2.0, secondScore = -2.0;
      for (final entry in ready) {
        final s = face.similarity(entry.face!);
        if (s > bestScore) {
          secondScore = bestScore;
          bestScore = s;
          best = entry;
        } else if (s > secondScore) {
          secondScore = s;
        }
      }
      if (best == null) continue;
      out.add(FaceMatch(
        face: face,
        entry: best,
        score: bestScore,
        margin: secondScore < -1 ? bestScore : bestScore - secondScore,
      ));
    }
    out.sort((a, b) => b.margin.compareTo(a.margin));
    return out;
  }

  // ---- headshots -----------------------------------------------------------

  static Future<void> _resolveHeadshots({
    required String sport,
    required String team,
    required String? pageUrl,
    required List<FaceRosterEntry> entries,
  }) async {
    if (entries.isEmpty) return;
    final page = (pageUrl ?? '').trim();
    if (page.isNotEmpty) {
      await _resolveFromPage(page, entries);
      return;
    }
    final s = sport.toLowerCase();
    if (s == 'hockey' || s == 'nhl') {
      await _resolveNhl(team, entries);
    } else if (s == 'baseball' || s == 'mlb') {
      for (final e in entries) {
        final id = e.player.playerId;
        if (id != null && RegExp(r'^\d+$').hasMatch(id)) {
          e.headshotUrl = 'https://img.mlbstatic.com/mlb-photos/image/upload/'
              'w_426,q_auto:best/v1/people/$id/headshot/67/current';
        }
      }
    }
    for (final e in entries) {
      if (e.headshotUrl == null) {
        e.problem ??= page.isEmpty && s != 'hockey' && s != 'baseball'
            ? 'No league headshots for $sport — paste a roster page link'
            : 'No headshot found';
      }
    }
  }

  static Future<void> _resolveNhl(
    String team,
    List<FaceRosterEntry> entries,
  ) async {
    final tri = NhlApiService.triCodeForTeamName(team) ??
        (team.trim().length == 3 ? team.trim().toUpperCase() : null);
    if (tri == null) return;
    try {
      final res = await http
          .get(Uri.https('api-web.nhle.com', '/v1/roster/$tri/current'))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final byId = <String, String>{};
      for (final group in ['forwards', 'defensemen', 'goalies']) {
        for (final p in (data[group] as List<dynamic>? ?? const [])) {
          if (p is Map && p['id'] != null && p['headshot'] is String) {
            byId[p['id'].toString()] = p['headshot'] as String;
          }
        }
      }
      for (final e in entries) {
        e.headshotUrl = byId[e.player.playerId];
      }
    } catch (_) {
      // Leave unresolved; the dialog lists who is missing.
    }
  }

  /// Any team roster page: pairs each player's name with the image URL
  /// nearest to it in the page source (HTML attributes or embedded JSON).
  static Future<void> _resolveFromPage(
    String pageUrl,
    List<FaceRosterEntry> entries,
  ) async {
    final base = Uri.tryParse(pageUrl);
    if (base == null || !base.hasScheme) {
      for (final e in entries) {
        e.problem = 'Not a web address';
      }
      return;
    }
    String html;
    try {
      final res = await http.get(base, headers: const {
        'User-Agent': 'Mozilla/5.0 (Macintosh) FloFile',
      }).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        for (final e in entries) {
          e.problem = 'Page returned ${res.statusCode}';
        }
        return;
      }
      html = utf8.decode(res.bodyBytes, allowMalformed: true);
    } catch (e) {
      for (final entry in entries) {
        entry.problem = 'Could not load page';
      }
      return;
    }
    html = html
        .replaceAll(r'\/', '/')
        .replaceAll(r'/', '/')
        .replaceAll('&amp;', '&')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'");
    final lower = html.toLowerCase();

    // Every image URL in the page with where it sits.
    final images = <({int at, String url})>[];
    final attr = RegExp(
      r'''(?:src|data-src|data-lazy-src|srcset|content|href)\s*=\s*["']([^"'\s>]+)''',
      caseSensitive: false,
    );
    final bare = RegExp(
      r'''https?://[^\s"'<>()\\]+?\.(?:jpe?g|png|webp)(?:\?[^\s"'<>()\\]*)?''',
      caseSensitive: false,
    );
    bool imageLike(String u) {
      final l = u.toLowerCase();
      if (l.contains('logo') || l.contains('sprite') || l.contains('icon')) {
        return false;
      }
      return RegExp(r'\.(jpe?g|png|webp)(\?|$)').hasMatch(l) ||
          l.contains('headshot') ||
          l.contains('/mugs/') ||
          l.contains('image');
    }

    for (final m in attr.allMatches(html)) {
      final u = m.group(1)!;
      if (imageLike(u)) images.add((at: m.start, url: u));
    }
    for (final m in bare.allMatches(html)) {
      final u = m.group(0)!;
      if (imageLike(u)) images.add((at: m.start, url: u));
    }
    if (images.isEmpty) {
      for (final e in entries) {
        e.problem = 'No images on the page (it may load them with script)';
      }
      return;
    }

    final claimed = <String, int>{};
    for (final e in entries) {
      final names = <String>{
        e.player.fullName.toLowerCase(),
        _lastFirst(e.player.fullName).toLowerCase(),
      }..removeWhere((n) => n.trim().length < 4);
      int? bestDist;
      String? bestUrl;
      for (final name in names) {
        for (var at = lower.indexOf(name);
            at >= 0;
            at = lower.indexOf(name, at + 1)) {
          for (final img in images) {
            final d = (img.at - at).abs();
            if (d <= 2500 && (bestDist == null || d < bestDist)) {
              bestDist = d;
              bestUrl = img.url;
            }
          }
        }
      }
      if (bestUrl == null) {
        e.problem = 'Name not found near a photo on the page';
        continue;
      }
      final first = bestUrl.split(',').first.trim().split(' ').first;
      final resolved = base.resolve(first).toString();
      e.headshotUrl = resolved;
      claimed[resolved] = (claimed[resolved] ?? 0) + 1;
    }
    // A photo nearest to several players is a team photo or a placeholder.
    for (final e in entries) {
      final u = e.headshotUrl;
      if (u != null && (claimed[u] ?? 0) > 2) {
        e.headshotUrl = null;
        e.problem = 'Only a shared or placeholder image near the name';
      }
    }
  }

  static String _lastFirst(String full) {
    final parts = full.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return full;
    return '${parts.last}, ${parts.sublist(0, parts.length - 1).join(' ')}';
  }

  static Future<void> _codeHeadshot(FaceRosterEntry entry) async {
    final url = entry.headshotUrl;
    if (url == null) return;
    Uint8List? bytes;
    try {
      final res =
          await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        bytes = res.bodyBytes;
      } else {
        entry.problem = 'Headshot returned ${res.statusCode}';
      }
    } catch (_) {
      entry.problem = 'Headshot download failed';
    }
    if (bytes == null) return;
    final faces = await FaceIdChannel.embed(
      bytes: bytes,
      maxPixelDimension: 1024,
      maxFaces: 1,
    );
    // [bytes] goes out of scope here; only the code is kept.
    if (faces.isEmpty) {
      entry.problem = 'No face found in headshot';
      return;
    }
    entry.face = faces.first;
    entry.problem = null;
  }
}
