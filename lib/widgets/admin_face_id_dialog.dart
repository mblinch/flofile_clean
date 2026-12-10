// Admin-only test: temporary face ID for the current edit session.
//
// Builds face codes from the session's roster headshots (league photos, or a
// pasted roster page), then compares face matches with the app's jersey
// reads on the current photo or on every photo in the session. Codes stay
// in memory only (see FaceRosterSession).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../screens/caption_v2/data/caption_v2_controller.dart';
import '../services/admin_service.dart';
import '../services/face_id/face_id_channel.dart';
import '../services/face_id/face_roster_session.dart';
import '../services/jersey_ocr_channel.dart';
import '../services/mlb_api_service.dart' show Player;
import '../theme/ff_tokens.dart';

bool get faceIdTestAvailable =>
    FaceIdChannel.supported && AdminService.isActuallyAdminSync();

Future<void> showAdminFaceIdDialog(
  BuildContext context,
  CaptionV2Controller controller,
) async {
  if (!faceIdTestAvailable) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _FaceIdDialog(controller: controller),
  );
}

class _PhotoRow {
  _PhotoRow(this.path);
  final String path;
  List<FaceMatch> faces = const [];
  List<JerseyOcrSuggestion> jersey = const [];

  /// The face judged to be the subject (sharpest, then biggest, most central).
  FaceMatch? get topFace => pickSubjectFace(faces);
  JerseyOcrSuggestion? get topJersey => jersey.isEmpty ? null : jersey.first;

  /// `agree` / `disagree` / `face only` / `jersey only` / `neither`.
  String verdict(double minMargin) {
    final f = topFace;
    final hasFace = f != null && f.margin >= minMargin;
    final j = topJersey;
    if (hasFace && j != null) {
      final inJersey = jersey.take(3).any((s) => _same(s.player, f.entry));
      return inJersey ? 'agree' : 'disagree';
    }
    if (hasFace) return 'face only';
    if (j != null) return 'jersey only';
    return 'neither';
  }

  static bool _same(Player player, FaceRosterEntry e) {
    final a = player.playerId ?? player.fullName;
    final b = e.player.playerId ?? e.player.fullName;
    return a == b;
  }
}

class _FaceIdDialog extends StatefulWidget {
  const _FaceIdDialog({required this.controller});
  final CaptionV2Controller controller;

  @override
  State<_FaceIdDialog> createState() => _FaceIdDialogState();
}

class _FaceIdDialogState extends State<_FaceIdDialog> {
  final _homeUrl = TextEditingController();
  final _awayUrl = TextEditingController();

  FaceRosterSession? _session;
  bool _busy = false;
  bool _cancel = false;
  int _done = 0;
  int _total = 0;
  String _label = '';
  String? _error;
  double _minMargin = kFaceConfidentMargin;

  _PhotoRow? _current;
  List<_PhotoRow> _rows = const [];

  CaptionV2Controller get c => widget.controller;

  String get _signature => FaceRosterSession.signatureFor(
        sport: c.sport,
        home: c.homeRoster,
        away: c.singleTeamMode ? const [] : c.awayRoster,
      );

  @override
  void initState() {
    super.initState();
    final existing = FaceRosterSession.current;
    if (existing != null && existing.signature == _signature) {
      _session = existing;
    } else {
      FaceRosterSession.clear();
    }
  }

  @override
  void dispose() {
    _cancel = true;
    _homeUrl.dispose();
    _awayUrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _cancel = false;
      _error = null;
      _label = 'Loading headshots';
      _done = 0;
      _total = 0;
      _rows = const [];
      _current = null;
    });
    try {
      final session = await FaceRosterSession.build(
        sport: c.sport,
        homeTeam: c.homeTeam,
        awayTeam: c.awayTeam,
        homeRoster: c.homeRoster,
        awayRoster: c.singleTeamMode ? const [] : c.awayRoster,
        homePageUrl: _homeUrl.text,
        awayPageUrl: _awayUrl.text,
        shouldContinue: () => !_cancel && mounted,
        onProgress: (d, t) {
          if (mounted) setState(() { _done = d; _total = t; });
        },
      );
      if (!mounted) return;
      setState(() => _session = session);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<_PhotoRow> _scan(String path) async {
    final row = _PhotoRow(path);
    final session = _session;
    if (session == null) return row;
    final faces = await FaceIdChannel.embed(path: path);
    row.faces = session.match(faces);
    final hits = await JerseyOcrChannel.recognize(
      path: path,
      customWords: c.ocrCustomWordsForDetectionTest(),
      sport: c.sport,
    );
    row.jersey = c.matchJerseyOcrHitsForDetectionTest(hits);
    return row;
  }

  Future<void> _matchCurrent() async {
    final path = c.currentPath;
    if (path == null) return;
    setState(() {
      _busy = true;
      _label = p.basename(path);
      _error = null;
    });
    final row = await _scan(path);
    if (!mounted) return;
    setState(() {
      _current = row;
      _busy = false;
    });
  }

  Future<void> _runAll() async {
    final paths = [...c.imagePaths];
    if (paths.isEmpty) return;
    setState(() {
      _busy = true;
      _cancel = false;
      _done = 0;
      _total = paths.length;
      _rows = const [];
      _error = null;
    });
    final rows = <_PhotoRow>[];
    for (final path in paths) {
      if (_cancel || !mounted) break;
      setState(() => _label = p.basename(path));
      rows.add(await _scan(path));
      if (!mounted) return;
      setState(() {
        _done = rows.length;
        _rows = [...rows];
      });
    }
    if (mounted) setState(() => _busy = false);
  }

  void _forget() {
    FaceRosterSession.clear();
    setState(() {
      _session = null;
      _rows = const [];
      _current = null;
    });
  }

  String _report() {
    final b = StringBuffer(
      'file\tverdict\tfaces\tface player\tface score\tface margin\tface quality\t'
      'jersey player\tjersey conf\tjersey read\n',
    );
    for (final r in _rows) {
      final f = r.topFace;
      final j = r.topJersey;
      b.writeln([
        p.basename(r.path),
        r.verdict(_minMargin),
        '${r.faces.length}',
        f?.entry.player.fullName ?? '',
        f?.score.toStringAsFixed(3) ?? '',
        f?.margin.toStringAsFixed(3) ?? '',
        f?.face.quality?.toStringAsFixed(2) ?? '',
        j?.player.fullName ?? '',
        j?.confidence.toStringAsFixed(2) ?? '',
        j?.matchedText ?? '',
      ].join('\t'));
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final tx = FfTokens.nocturneTx;
    final t2 = FfTokens.nocturneT2;
    TextStyle style(double size, Color color, [FontWeight? w]) => TextStyle(
          fontFamily: FfTokens.fontFamily,
          fontSize: size,
          color: color,
          fontWeight: w ?? FontWeight.w500,
        );

    Widget urlField(String team, TextEditingController ctl) => TextField(
          controller: ctl,
          enabled: !_busy,
          style: style(12, tx),
          decoration: InputDecoration(
            isDense: true,
            labelText: '${team.isEmpty ? 'Team' : team} roster page (optional)',
            labelStyle: style(11, t2),
            hintText: 'Leave blank to use league headshots (NHL, MLB)',
            hintStyle: style(11, t2),
          ),
        );

    Widget faceThumb(FaceEmbedding? f, {double size = 36}) => ClipRRect(
          borderRadius: BorderRadius.circular(size / 2),
          child: SizedBox(
            width: size,
            height: size,
            child: f?.thumb == null
                ? ColoredBox(
                    color: FfTokens.nocturneT2.withValues(alpha: 0.2),
                    child: Icon(Icons.close, size: size * 0.5, color: t2),
                  )
                : Image.memory(f!.thumb!, fit: BoxFit.cover),
          ),
        );

    Widget matchList(_PhotoRow row) {
      if (row.faces.isEmpty) {
        return Text('No faces found.', style: style(12, t2));
      }
      final jerseyTop = row.jersey.take(3).map((s) =>
          '${s.player.fullName} (#${s.jersey}, ${s.confidence.toStringAsFixed(2)})');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Jersey read: ${jerseyTop.isEmpty ? 'nothing' : jerseyTop.join(', ')}',
            style: style(12, t2),
          ),
          const SizedBox(height: 6),
          for (final m in [
            if (row.topFace != null) row.topFace!,
            ...row.faces.where((m) => !identical(m, row.topFace)),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                faceThumb(m.face),
                const SizedBox(width: 6),
                faceThumb(m.entry.face),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${identical(m, row.topFace) ? 'Subject: ' : ''}'
                    '${m.entry.player.fullName} #${m.entry.player.jerseyNumber ?? '?'}'
                    '  score ${m.score.toStringAsFixed(3)}'
                    '  margin ${m.margin.toStringAsFixed(3)}'
                    '${m.face.quality == null ? '' : '  quality ${m.face.quality!.toStringAsFixed(2)}'}',
                    style: style(12, m.margin >= _minMargin ? tx : t2),
                  ),
                ),
              ]),
            ),
        ],
      );
    }

    final session = _session;
    final counts = <String, int>{};
    for (final r in _rows) {
      final v = r.verdict(_minMargin);
      counts[v] = (counts[v] ?? 0) + 1;
    }
    final both = (counts['agree'] ?? 0) + (counts['disagree'] ?? 0);
    final missing = session?.entries.where((e) => !e.ready).toList() ?? const [];

    return AlertDialog(
      backgroundColor: FfTokens.nocturneEl,
      title: Text('Face ID test (admin)', style: style(16, tx, FontWeight.w600)),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Faces are coded on this Mac and kept in memory for this '
                'session only. Headshot images are not saved.',
                style: style(11, t2),
              ),
              const SizedBox(height: 10),
              urlField(c.homeTeam, _homeUrl),
              if (!c.singleTeamMode) ...[
                const SizedBox(height: 6),
                urlField(c.awayTeam, _awayUrl),
              ],
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 6, children: [
                FilledButton(
                  onPressed: _busy ||
                          (c.homeRoster.isEmpty && c.awayRoster.isEmpty)
                      ? null
                      : _load,
                  child: Text(session == null ? 'Load headshots' : 'Reload headshots'),
                ),
                OutlinedButton(
                  onPressed: _busy || session == null || c.currentPath == null
                      ? null
                      : _matchCurrent,
                  child: const Text('Match this photo'),
                ),
                OutlinedButton(
                  onPressed:
                      _busy || session == null || c.imagePaths.isEmpty ? null : _runAll,
                  child: Text('Test all photos (${c.imagePaths.length})'),
                ),
                TextButton(
                  onPressed: _busy || session == null ? null : _forget,
                  child: const Text('Forget faces'),
                ),
              ]),
              if (_busy) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(
                    child: Text('$_done / $_total  $_label',
                        style: style(11, t2), overflow: TextOverflow.ellipsis),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _cancel = true),
                    child: const Text('Stop'),
                  ),
                ]),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: style(12, FfTokens.danger)),
              ],
              if (session != null) ...[
                const SizedBox(height: 14),
                Text(
                  '${session.readyCount} of ${session.entries.length} players have a face code',
                  style: style(13, tx, FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(spacing: 4, runSpacing: 4, children: [
                  for (final e in session.entries)
                    Tooltip(
                      message: '${e.player.fullName} #${e.player.jerseyNumber ?? '?'}'
                          '${e.problem == null ? '' : '\n${e.problem}'}',
                      child: faceThumb(e.face, size: 30),
                    ),
                ]),
                if (missing.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Missing: ${missing.take(8).map((e) => '${e.player.fullName} (${e.problem ?? 'no headshot'})').join('; ')}'
                    '${missing.length > 8 ? '; +${missing.length - 8} more' : ''}',
                    style: style(11, t2),
                  ),
                ],
              ],
              if (_current != null) ...[
                const SizedBox(height: 14),
                Text('This photo: ${p.basename(_current!.path)}',
                    style: style(13, tx, FontWeight.w600)),
                const SizedBox(height: 6),
                matchList(_current!),
              ],
              if (_rows.isNotEmpty) ...[
                const SizedBox(height: 14),
                Row(children: [
                  Text('Minimum margin ${_minMargin.toStringAsFixed(3)}',
                      style: style(12, t2)),
                  Expanded(
                    child: Slider(
                      value: _minMargin,
                      max: 0.2,
                      divisions: 40,
                      onChanged: (v) => setState(() => _minMargin = v),
                    ),
                  ),
                ]),
                Text(
                  '${_rows.length} photos — face and jersey both named someone on $both: '
                  'agree ${counts['agree'] ?? 0}, disagree ${counts['disagree'] ?? 0}'
                  '${both == 0 ? '' : ' (${((counts['agree'] ?? 0) * 100 / both).toStringAsFixed(0)}% agree)'}',
                  style: style(13, tx, FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  'Face only ${counts['face only'] ?? 0}, jersey only '
                  '${counts['jersey only'] ?? 0}, neither ${counts['neither'] ?? 0}',
                  style: style(12, t2),
                ),
                TextButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _report()));
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(content: Text('Report copied (tab-separated)')),
                    );
                  },
                  child: const Text('Copy report'),
                ),
                for (final r in _rows.where((r) => r.verdict(_minMargin) == 'disagree').take(12))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Disagree: ${p.basename(r.path)}',
                            style: style(12, FfTokens.danger, FontWeight.w600)),
                        matchList(r),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _cancel = true;
            Navigator.of(context).pop();
          },
          child: const Text('Close'),
        ),
      ],
    );
  }
}
