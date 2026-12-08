import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_tokens.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_transfer_payload.dart';
import '../data/caption_v2_controller.dart';
import '../widgets/frame_status_dot.dart';
import '../widgets/quiet_filter_field.dart';
import 'caption_v2_photo_actions.dart';

/// A gap this long between camera capture times starts a new time heading
/// in the Story list. Capture time only: it says nothing about the game.
const Duration kStoryHeadingGap = Duration(minutes: 8);

// ---------------------------------------------------------------------------
// What a photo's caption says (from the buttons you pressed, never a guess)
// ---------------------------------------------------------------------------

/// One Story row's words, read from the caption you made for the photo.
class StoryCaption {
  const StoryCaption({
    required this.numbers,
    required this.players,
    required this.verb,
    required this.caption,
    required this.tag,
    required this.captioned,
    required this.sent,
  });

  /// Jersey numbers of the players in the caption, main subject first.
  final List<String> numbers;

  /// Players in the caption, main subject first: "#34 Auston Matthews".
  final List<String> players;

  /// The verb you picked ("Skates against"); for a caption typed or saved
  /// before the click log, the verb whose wording the caption uses.
  final String verb;

  /// The full caption text.
  final String caption;

  /// Timing tag (PRE, 1ST, Q2…) only when your caption states it.
  final String? tag;
  final bool captioned;
  final bool sent;

  /// The players line: "#34 Auston Matthews · #23 Carter Verhaeghe".
  String get playersLine => players.isNotEmpty
      ? players.join('  ·  ')
      : numbers.map((n) => '#$n').join(' ');

  /// Players + verb, the row's title.
  String get title => [
        if (playersLine.isNotEmpty) playersLine,
        if (verb.isNotEmpty) verb,
      ].join('  ');
}

List<CaptionClickPlayer> _orderedPlayers(CaptionClickSnapshot clicks) {
  final players = [...clicks.players];
  final primary = players.indexWhere((pl) => pl.primary);
  if (primary > 0) players.insert(0, players.removeAt(primary));
  return players;
}

String _verbOf(CaptionV2Controller controller, CaptionClickSnapshot clicks) {
  final custom = clicks.customVerb.trim();
  if (custom.isNotEmpty) return custom;
  final key = clicks.verb?.trim() ?? '';
  if (key.isEmpty) return '';
  final label = controller.verbDefinition(key)?.label.trim() ?? '';
  return label.isNotEmpty ? label : key;
}

/// Only the timing you picked: the period button behind the caption, or the
/// timing words of a caption you saved in FloFile. Never inferred from
/// capture time, neighbouring photos, or someone else's caption on file.
String? _storyTimingTag(
  CaptionV2Controller controller,
  String path,
  CaptionClickSnapshot? clicks,
) {
  if (clicks != null && clicks.hasButtons) return controller.timingTagFor(clicks);
  if (!controller.isFloCaptioned(path)) return null;
  final text = controller.fileCaptionByPath[path] ?? '';
  if (text.trim().isEmpty) return null;
  return controller.timingTagFromCaptionText(text);
}

/// Drop a leading dateline ("TORONTO, CANADA - DECEMBER 3: ") so the row
/// starts with what happens in the photo.
String _withoutDateline(String text) {
  final colon = text.indexOf(': ');
  if (colon <= 0 || colon > 70) return text;
  final head = text.substring(0, colon);
  if (head != head.toUpperCase()) return text;
  final rest = text.substring(colon + 2).trim();
  return rest.isEmpty ? text : rest;
}

bool storyIsCaptioned(CaptionV2Controller controller, String path) =>
    controller.isFloCaptioned(path) ||
    controller.isOnFile(path) ||
    controller.sentImages.contains(path);

/// The caption text for [path]: the live caption on the open photo,
/// otherwise the caption saved in the file.
String storyCaptionText(CaptionV2Controller controller, String path) {
  if (path == controller.currentPath) {
    final live = controller.displayedCaption.trim();
    if (live.isNotEmpty) return live;
  }
  return (controller.fileCaptionByPath[path] ?? '').trim();
}

final Map<String, String> _verbFromTextCache = {};

/// The verb whose caption wording ("walks through the hallway tunnel")
/// appears in [text]. Reads your caption's words; empty when none match.
String _verbFromText(CaptionV2Controller controller, String text) {
  final body = _withoutDateline(text).toLowerCase();
  if (body.isEmpty) return '';
  final key = '${controller.verbCatalog.sport}\u0000$body';
  final cached = _verbFromTextCache[key];
  if (cached != null) return cached;
  var best = '';
  var bestLen = 0;
  var bestAt = 1 << 30;
  for (final verb in controller.verbCatalog.byKey.values) {
    for (final phrase in [
      verb.singularPhrase,
      verb.pluralPhrase,
      verb.ingPhrase,
    ]) {
      final ph = phrase.trim().toLowerCase();
      if (ph.length < 4) continue;
      final at = body.indexOf(ph);
      if (at < 0) continue;
      if (ph.length > bestLen || (ph.length == bestLen && at < bestAt)) {
        best = verb.label.trim().isNotEmpty ? verb.label.trim() : verb.key;
        bestLen = ph.length;
        bestAt = at;
      }
    }
  }
  if (_verbFromTextCache.length > 2000) _verbFromTextCache.clear();
  _verbFromTextCache[key] = best;
  return best;
}

/// A capitalised name of up to four words right before "#NN".
final RegExp _namedNumber = RegExp(
  r"(\p{Lu}[\p{L}'’.\-]*(?:\s+\p{Lu}[\p{L}'’.\-]*){0,3})\s+#(\d{1,3})\b",
  unicode: true,
);

StoryCaption storyCaptionFor(CaptionV2Controller controller, String path) {
  final captioned = storyIsCaptioned(controller, path);
  final sent = controller.sentImages.contains(path);
  final clicks = controller.storyClicksFor(path);
  final text = storyCaptionText(controller, path).replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  final numbers = <String>[];
  final players = <String>[];
  var verb = '';
  if (clicks != null && clicks.hasButtons) {
    verb = _verbOf(controller, clicks);
    for (final pl in _orderedPlayers(clicks)) {
      final j = (pl.jerseyNumber ?? '').trim();
      final name = pl.fullName.trim();
      if (j.isNotEmpty && !numbers.contains(j)) numbers.add(j);
      final line = [if (j.isNotEmpty) '#$j', if (name.isNotEmpty) name]
          .join(' ');
      if (line.isNotEmpty && !players.contains(line)) players.add(line);
    }
  }
  if (text.isNotEmpty) {
    if (numbers.isEmpty) {
      // "Auston Matthews #34 of the…": the name right before each number.
      for (final m in _namedNumber.allMatches(text)) {
        final j = m.group(2)!;
        if (numbers.contains(j)) continue;
        numbers.add(j);
        players.add('#$j ${m.group(1)!.trim()}');
      }
      for (final m in RegExp(r'#(\d{1,3})\b').allMatches(text)) {
        final j = m.group(1)!;
        if (!numbers.contains(j)) {
          numbers.add(j);
          players.add('#$j');
        }
      }
    }
    if (verb.isEmpty) verb = _verbFromText(controller, text);
  }
  return StoryCaption(
    numbers: numbers,
    players: players,
    verb: verb,
    caption: text,
    tag: _storyTimingTag(controller, path, clicks),
    captioned: captioned || text.isNotEmpty,
    sent: sent,
  );
}

// ---------------------------------------------------------------------------
// Search: find photos by what their captions say
// ---------------------------------------------------------------------------

/// True when every word of [query] is found in [path]'s caption: player
/// names, jersey numbers (#88 or 88), the verb, the caption's words, the
/// timing tag, or the file name.
bool storyMatchesQuery(
  CaptionV2Controller controller,
  String path,
  String query,
) {
  final terms = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
  if (terms.isEmpty) return true;
  final clicks = controller.storyClicksFor(path);
  final jerseys = <String>{};
  final words = StringBuffer();
  if (clicks != null) {
    for (final pl in clicks.players) {
      words
        ..write(pl.fullName)
        ..write(' ');
      final j = (pl.jerseyNumber ?? '').trim();
      if (j.isNotEmpty) jerseys.add(j);
    }
    words
      ..write(_verbOf(controller, clicks))
      ..write(' ')
      ..write(clicks.verb ?? '')
      ..write(' ')
      ..write(clicks.celebration ?? '')
      ..write(' ');
  }
  final text = controller.fileCaptionByPath[path] ?? '';
  words
    ..write(text)
    ..write(' ')
    ..write(controller.photoTimingTag(path) ?? '')
    ..write(' ')
    ..write(p.basename(path));
  final hay = words.toString().toLowerCase();
  for (final raw in terms) {
    final term = raw.startsWith('#') ? raw.substring(1) : raw;
    if (term.isEmpty) continue;
    if (RegExp(r'^\d+$').hasMatch(term)) {
      if (jerseys.contains(term)) continue;
      if (RegExp('(^|[^0-9])$term(?![0-9])').hasMatch(hay)) continue;
      return false;
    }
    if (!hay.contains(term)) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Story items (shooting order, time headings, collapsed uncaptioned runs)
// ---------------------------------------------------------------------------

enum StoryItemKind { heading, photo, uncaptioned }

class StoryItem {
  StoryItem.heading(this.at)
      : kind = StoryItemKind.heading,
        paths = const [];
  StoryItem.photo(String path)
      : kind = StoryItemKind.photo,
        at = null,
        paths = [path];
  StoryItem.uncaptioned(this.paths)
      : kind = StoryItemKind.uncaptioned,
        at = null;

  final StoryItemKind kind;

  /// Heading time; null heading = "No capture time".
  final DateTime? at;
  final List<String> paths;
  String get path => paths.first;
}

/// Photos in the order you shot them. Photos with no capture time go last.
List<String> storyOrder(CaptionV2Controller controller, Iterable<String> all) {
  final timed = <String>[];
  final untimed = <String>[];
  for (final path in all) {
    (controller.captureByPath[path] == null ? untimed : timed).add(path);
  }
  timed.sort((a, b) {
    final c =
        controller.captureByPath[a]!.compareTo(controller.captureByPath[b]!);
    return c != 0 ? c : p.basename(a).compareTo(p.basename(b));
  });
  untimed.sort((a, b) => p.basename(a).compareTo(p.basename(b)));
  return [...timed, ...untimed];
}

/// Story list items for [ordered] photos. With a [query], only matching
/// photos show (each as its own row). Without one, runs of uncaptioned
/// photos collapse into one line; [keepRow] (the open photo) always gets
/// its own row so you can see where you are.
List<StoryItem> buildStoryItems(
  CaptionV2Controller controller,
  List<String> ordered, {
  String query = '',
  String? keepRow,
}) {
  final searching = query.trim().isNotEmpty;
  final items = <StoryItem>[];
  DateTime? prev;
  var untimedHeading = false;
  List<String>? run;
  for (final path in ordered) {
    final at = controller.captureByPath[path];
    // Time headings follow every photo's capture time, filtered or not, so
    // a search result sits under the same heading as in the full story.
    final newHeading = at != null
        ? (prev == null || at.difference(prev) > kStoryHeadingGap)
        : !untimedHeading;
    if (at != null) prev = at;
    final include = !searching || storyMatchesQuery(controller, path, query);
    if (newHeading) {
      run = null;
      if (at == null) untimedHeading = true;
      // Drop a heading that ended up with nothing under it.
      if (items.isNotEmpty && items.last.kind == StoryItemKind.heading) {
        items.removeLast();
      }
      items.add(StoryItem.heading(at));
    }
    if (!include) continue;
    final captioned = storyIsCaptioned(controller, path);
    if (searching || captioned || path == keepRow) {
      run = null;
      items.add(StoryItem.photo(path));
      continue;
    }
    if (run == null) {
      run = [path];
      items.add(StoryItem.uncaptioned(run));
    } else {
      run.add(path);
    }
  }
  if (items.isNotEmpty && items.last.kind == StoryItemKind.heading) {
    items.removeLast();
  }
  return items;
}

String storyClock(DateTime t, {bool meridiem = false}) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return meridiem ? '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}' : '$h:$m';
}

// ---------------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------------

/// Grid | Story text switch for the thumbnail panel.
class GridStorySwitch extends StatelessWidget {
  const GridStorySwitch({
    super.key,
    required this.story,
    required this.tokens,
    required this.onChanged,
    this.scale = 1,
    this.compact = false,
  });

  final bool story;
  final FfTokens tokens;
  final ValueChanged<bool> onChanged;
  final double scale;

  /// Icons instead of words, for a narrow panel.
  final bool compact;

  Widget _seg(String label, String tip, bool on, VoidCallback onTap) {
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 400),
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: EdgeInsets.symmetric(
              horizontal: 8 * scale,
              vertical: 3 * scale,
            ),
            decoration: BoxDecoration(
              color: on ? const Color(0xFF262A30) : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: compact
                ? PhosphorIcon(
                    label == 'Grid'
                        ? PhosphorIconsRegular.squaresFour
                        : PhosphorIconsRegular.listBullets,
                    size: 13 * scale,
                    color: on ? tokens.text : tokens.textTertiary,
                  )
                : Text(
                    label,
                    style: TextStyle(
                      fontFamily: FfTokens.fontFamily,
                      fontSize: 11.5 * scale,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                      color: on ? tokens.text : tokens.textTertiary,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFF0C0E11),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _seg('Grid', 'Thumbnail grid', !story, () => onChanged(false)),
          _seg(
            'Story',
            'Photos in the order you shot them, with the verb and players '
                'from each caption',
            story,
            () => onChanged(true),
          ),
        ],
      ),
    );
  }
}

/// Search field for captions (players, #, verb, words). Enter jumps to the
/// first match, ↑ / ↓ step through matches, Esc clears.
class StorySearchField extends StatelessWidget {
  const StorySearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.tokens,
    required this.matchCount,
    required this.onChanged,
    required this.onSubmit,
    required this.onStep,
    this.height = 26,
    this.fontSize = 12.5,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final FfTokens tokens;
  final int? matchCount;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  final ValueChanged<int> onStep;
  final double height;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final count = matchCount;
    return QuietFilterField(
      controller: controller,
      focusNode: focusNode,
      tokens: tokens,
      height: height,
      fontSize: fontSize,
      hint: '',
      fillColor: FfTokens.nocturneSunken,
      onChanged: onChanged,
      onSubmitted: (_) => onSubmit(),
      trailing: count == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                count == 1 ? '1 photo' : '$count photos',
                style: tokens.microStyle.copyWith(
                  color: count == 0 ? FfTokens.accent2 : tokens.textTertiary,
                ),
              ),
            ),
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowDown) {
          onStep(1);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          onStep(-1);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.escape && event is KeyDownEvent) {
          if (controller.text.isNotEmpty) {
            controller.clear();
            onChanged('');
          } else {
            node.unfocus();
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
  }
}

/// The Story list: one row per captioned photo in shooting order.
class CaptionV2StoryList extends StatefulWidget {
  const CaptionV2StoryList({
    super.key,
    required this.controller,
    required this.tokens,
    required this.paths,
    this.query = '',
    this.scale = 1,
    this.onPicked,
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;

  /// Photos to tell the story of (any order; the list sorts by capture).
  final List<String> paths;
  final String query;
  final double scale;
  final ValueChanged<String>? onPicked;

  @override
  State<CaptionV2StoryList> createState() => _CaptionV2StoryListState();
}

class _CaptionV2StoryListState extends State<CaptionV2StoryList> {
  final _scroll = ScrollController();
  String? _shownCurrent;
  final _currentRowKey = GlobalKey();

  CaptionV2Controller get controller => widget.controller;
  FfTokens get tokens => widget.tokens;
  double get s => widget.scale;

  double get _headingH => 30 * s;
  /// Estimate only: rows grow with the caption. Used to get near an
  /// off-screen row before revealing it exactly.
  double get _rowH => 96 * s;
  double get _runH => 38 * s;
  double get _pad => 8 * s;

  double _heightOf(StoryItem item) => switch (item.kind) {
        StoryItemKind.heading => _headingH,
        StoryItemKind.photo => _rowH,
        StoryItemKind.uncaptioned => _runH,
      };

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _pick(String path) {
    final i = controller.imagePaths.indexOf(path);
    if (i < 0) return;
    if (i != controller.currentIndex) controller.goToIndex(i);
    widget.onPicked?.call(path);
  }

  /// Keep the open photo's row on screen when it changes (arrow keys, grid).
  void _followCurrent(List<StoryItem> items) {
    final current = controller.currentPath;
    if (current == null || current == _shownCurrent) return;
    _shownCurrent = current;
    var estimate = _pad + 28 * s;
    var found = false;
    for (final item in items) {
      if (item.paths.contains(current)) {
        found = true;
        break;
      }
      estimate += _heightOf(item);
    }
    if (!found) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_reveal()) return;
      // Row not built yet (far off screen): jump near it, then reveal.
      final pos = _scroll.position;
      _scroll.jumpTo(
        (estimate - pos.viewportDimension / 2).clamp(0.0, pos.maxScrollExtent),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(animate: false);
      });
    });
  }

  /// Scroll the open photo's row into view; false when it isn't built.
  bool _reveal({bool animate = true}) {
    final ro = _currentRowKey.currentContext?.findRenderObject();
    if (ro == null || !_scroll.hasClients) return false;
    final viewport = RenderAbstractViewport.maybeOf(ro);
    if (viewport == null) return false;
    final pos = _scroll.position;
    final showTop = viewport.getOffsetToReveal(ro, 0).offset;
    final showBottom = viewport.getOffsetToReveal(ro, 1).offset;
    if (pos.pixels <= showTop + 0.5 && pos.pixels >= showBottom - 0.5) {
      return true;
    }
    final to = viewport
        .getOffsetToReveal(ro, 0.5)
        .offset
        .clamp(0.0, pos.maxScrollExtent);
    if (animate) {
      _scroll.animateTo(
        to,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scroll.jumpTo(to);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final ordered = storyOrder(controller, widget.paths);
    final searching = widget.query.trim().isNotEmpty;
    final items = buildStoryItems(
      controller,
      ordered,
      query: widget.query,
      keepRow: controller.currentPath,
    );
    _followCurrent(items);
    final captioned =
        ordered.where((path) => storyIsCaptioned(controller, path)).length;
    final sent =
        ordered.where((path) => controller.sentImages.contains(path)).length;
    final matches = searching
        ? items.where((i) => i.kind == StoryItemKind.photo).length
        : 0;
    final summary = searching
        ? '$matches match${matches == 1 ? '' : 'es'} · $captioned captioned'
        : '$captioned captioned · $sent sent';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    searching
                        ? 'No captions say “${widget.query.trim()}”'
                        : 'No photos yet',
                    style: tokens.metaStyle,
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(_pad, _pad, _pad, _pad),
                  itemCount: items.length + 1,
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return SizedBox(
                        height: 28 * s,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Padding(
                            padding: EdgeInsets.only(right: 4 * s),
                            child: Text(
                              summary,
                              style: tokens.microStyle.copyWith(
                                fontSize: 11 * s,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      );
                    }
                    final item = items[i - 1];
                    if (item.kind == StoryItemKind.photo) {
                      final selected = item.path == controller.currentPath;
                      return _StoryRow(
                        key: selected ? _currentRowKey : null,
                        controller: controller,
                        tokens: tokens,
                        path: item.path,
                        scale: s,
                        selected: selected,
                        query: widget.query,
                        onTap: () => _pick(item.path),
                      );
                    }
                    return SizedBox(
                      height: _heightOf(item),
                      child: item.kind == StoryItemKind.heading
                          ? _heading(item)
                          : _run(item),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _heading(StoryItem item) {
    final at = item.at;
    return Padding(
      padding: EdgeInsets.fromLTRB(2 * s, 10 * s, 2 * s, 4 * s),
      child: Row(
        children: [
          Text(
            at == null ? 'NO CAPTURE TIME' : storyClock(at, meridiem: true),
            style: tokens.monoMetaStyle.copyWith(
              fontSize: 10.5 * s,
              fontWeight: FontWeight.w700,
              color: tokens.textSecondary,
            ),
          ),
          SizedBox(width: 8 * s),
          Expanded(
            child: Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
        ],
      ),
    );
  }

  Widget _run(StoryItem item) {
    final n = item.paths.length;
    final from = controller.captureByPath[item.paths.first];
    final to = controller.captureByPath[item.paths.last];
    final range = from == null
        ? ''
        : (to == null || storyClock(from) == storyClock(to))
            ? storyClock(from)
            : '${storyClock(from)} – ${storyClock(to)}';
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4 * s, horizontal: 2 * s),
      child: _StoryRunLine(
        tokens: tokens,
        label: '$n photo${n == 1 ? '' : 's'} not captioned',
        range: range,
        scale: s,
        onTap: () => _pick(item.paths.first),
      ),
    );
  }
}

class _StoryRunLine extends StatefulWidget {
  const _StoryRunLine({
    required this.tokens,
    required this.label,
    required this.range,
    required this.scale,
    required this.onTap,
  });

  final FfTokens tokens;
  final String label;
  final String range;
  final double scale;
  final VoidCallback onTap;

  @override
  State<_StoryRunLine> createState() => _StoryRunLineState();
}

class _StoryRunLineState extends State<_StoryRunLine> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    final s = widget.scale;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Tooltip(
          message: 'Go to the first of these photos',
          waitDuration: const Duration(milliseconds: 600),
          child: CustomPaint(
            painter: _DashedBorderPainter(
              color: _hover ? t.textTertiary : t.divider,
              radius: 7,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 10 * s),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: FfTokens.fontFamily,
                        fontSize: 11.5 * s,
                        color: _hover ? t.textSecondary : t.textTertiary,
                      ),
                    ),
                  ),
                  Text(
                    widget.range,
                    style: t.monoMetaStyle.copyWith(
                      fontSize: 10.5 * s,
                      color: t.textTertiary,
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

class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(radius),
        ).deflate(0.5),
      );
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 4), paint);
        d += 7;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}

class _StoryRow extends StatefulWidget {
  const _StoryRow({
    super.key,
    required this.controller,
    required this.tokens,
    required this.path,
    required this.scale,
    required this.selected,
    required this.onTap,
    this.query = '',
  });

  final CaptionV2Controller controller;
  final FfTokens tokens;
  final String path;
  final double scale;
  final bool selected;
  final VoidCallback onTap;

  /// Search words to highlight in the caption.
  final String query;

  @override
  State<_StoryRow> createState() => _StoryRowState();
}

class _StoryRowState extends State<_StoryRow> {
  bool _hover = false;

  /// [text] with the search words marked.
  List<TextSpan> _highlighted(String text, TextStyle base, TextStyle mark) {
    final terms = widget.query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .map((t) => t.startsWith('#') ? t.substring(1) : t)
        .where((t) => t.isNotEmpty)
        .toList();
    if (terms.isEmpty) return [TextSpan(text: text, style: base)];
    final pattern = RegExp(
      terms.map(RegExp.escape).join('|'),
      caseSensitive: false,
    );
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in pattern.allMatches(text)) {
      if (m.start > at) {
        spans.add(TextSpan(text: text.substring(at, m.start), style: base));
      }
      spans.add(TextSpan(text: m.group(0), style: mark));
      at = m.end;
    }
    if (at < text.length) {
      spans.add(TextSpan(text: text.substring(at), style: base));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = widget.tokens;
    final s = widget.scale;
    final path = widget.path;
    final info = storyCaptionFor(c, path);
    final at = c.captureByPath[path];
    final thumbH = 44 * s;
    final thumbW = thumbH * 1.45;
    final titleStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 13 * s,
      fontWeight: FontWeight.w700,
      color: t.text,
      height: 1.25,
    );
    final verbStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12 * s,
      fontWeight: FontWeight.w600,
      color: t.text.withValues(alpha: 0.82),
      height: 1.25,
    );
    final captionStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 11.5 * s,
      height: 1.35,
      color: t.textSecondary,
    );
    final markStyle = captionStyle.copyWith(
      color: t.text,
      fontWeight: FontWeight.w600,
      backgroundColor: FfTokens.nocturneAccentDeep,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTapDown: (details) => showCaptionV2PhotoMenu(
          context: context,
          controller: c,
          imagePath: path,
          position: details.globalPosition,
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: EdgeInsets.symmetric(vertical: 2 * s),
          padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 7 * s),
          decoration: BoxDecoration(
            color: widget.selected
                ? FfTokens.nocturneAccentRow
                : _hover
                    ? Colors.white.withValues(alpha: 0.04)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: widget.selected
                  ? FfTokens.nocturneAccentEdge
                  : Colors.transparent,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: thumbW,
                height: thumbH,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: ColoredBox(
                        color: FfTokens.nocturneSunken,
                        child: OrientedFilePreview(
                          path: path,
                          version: c.imageContentStamp(path),
                          fit: BoxFit.cover,
                          cacheWidth: (thumbW * 3).round(),
                          filterQuality: FilterQuality.medium,
                        ),
                      ),
                    ),
                    if (info.captioned || info.sent)
                      Positioned(
                        top: 2,
                        right: 2,
                        child: FrameStatusBadges(
                          saved: true,
                          sent: info.sent,
                          iconSize: 8 * s,
                          badgeSize: 13 * s,
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(width: 10 * s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: info.title.isEmpty
                              ? Text(
                                  info.caption.isEmpty
                                      ? 'Not captioned yet'
                                      : p.basename(path),
                                  style: titleStyle.copyWith(
                                    fontWeight: FontWeight.w500,
                                    color: t.textTertiary,
                                  ),
                                )
                              : Text(
                                  info.playersLine.isNotEmpty
                                      ? info.playersLine
                                      : info.verb,
                                  style: titleStyle,
                                ),
                        ),
                        SizedBox(width: 8 * s),
                        if (info.tag != null) ...[
                          Tooltip(
                            message: 'Timing from your caption',
                            waitDuration: const Duration(milliseconds: 500),
                            child: Container(
                              margin: EdgeInsets.only(top: 1 * s),
                              padding: EdgeInsets.symmetric(
                                horizontal: 4 * s,
                                vertical: 1 * s,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.07),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                info.tag!,
                                style: t.monoMetaStyle.copyWith(
                                  fontSize: 9 * s,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                  color: t.textSecondary,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(width: 6 * s),
                        ],
                        if (at != null)
                          Padding(
                            padding: EdgeInsets.only(top: 1 * s),
                            child: Text(
                              storyClock(at),
                              style: t.monoMetaStyle.copyWith(
                                fontSize: 10.5 * s,
                                color: t.textTertiary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (info.playersLine.isNotEmpty &&
                        info.verb.isNotEmpty) ...[
                      SizedBox(height: 2 * s),
                      Text(info.verb, style: verbStyle),
                    ],
                    if (info.caption.isNotEmpty) ...[
                      SizedBox(height: 4 * s),
                      SelectionContainer.disabled(
                        child: Text.rich(
                          TextSpan(
                            children: _highlighted(
                              info.caption,
                              captionStyle,
                              markStyle,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Icon for the search button in Grid mode.
const IconData kStorySearchIcon = PhosphorIconsRegular.magnifyingGlass;

// ---------------------------------------------------------------------------
// Story pop-up: the same list, larger, over the whole window
// ---------------------------------------------------------------------------

/// Opens the Story list in a large pop-up. [query] is the thumbnail panel's
/// search text, so a search carries over both ways.
Future<void> showCaptionV2StoryPopup(
  BuildContext context,
  CaptionV2Controller controller, {
  TextEditingController? query,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => _CaptionV2StoryPopup(controller: controller, query: query),
  );
}

class _CaptionV2StoryPopup extends StatefulWidget {
  const _CaptionV2StoryPopup({required this.controller, this.query});

  final CaptionV2Controller controller;
  final TextEditingController? query;

  @override
  State<_CaptionV2StoryPopup> createState() => _CaptionV2StoryPopupState();
}

class _CaptionV2StoryPopupState extends State<_CaptionV2StoryPopup> {
  TextEditingController? _ownQuery;
  TextEditingController get _query =>
      widget.query ?? (_ownQuery ??= TextEditingController());
  FocusNode? _focusStore;
  FocusNode get _focus =>
      _focusStore ??= FocusNode(debugLabel: 'Story pop-up search');

  CaptionV2Controller get controller => widget.controller;

  @override
  void dispose() {
    _ownQuery?.dispose();
    _focusStore?.dispose();
    super.dispose();
  }

  List<String> _matches() {
    final ordered = storyOrder(controller, controller.imagePaths);
    final q = _query.text;
    if (q.trim().isEmpty) return ordered;
    return [
      for (final path in ordered)
        if (storyMatchesQuery(controller, path, q)) path,
    ];
  }

  void _step(int delta, {bool fromStart = false}) {
    final matches = _matches();
    if (matches.isEmpty) return;
    final at = matches.indexOf(controller.currentPath ?? '');
    final next = fromStart || at < 0
        ? (delta < 0 ? matches.length - 1 : 0)
        : (at + delta).clamp(0, matches.length - 1);
    final i = controller.imagePaths.indexOf(matches[next]);
    if (i >= 0 && i != controller.currentIndex) controller.goToIndex(i);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: Colors.transparent,
      child: Container(
        width: size.width * 0.92,
        height: size.height * 0.88,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
          border: Border.all(color: tokens.divider),
          boxShadow: const [
            BoxShadow(
              color: Colors.black54,
              blurRadius: 24,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: AnimatedBuilder(
          animation: Listenable.merge([controller, _query]),
          builder: (context, _) {
            final searching = _query.text.trim().isNotEmpty;
            return Column(
              children: [
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: tokens.badgeFill,
                    border: Border(bottom: BorderSide(color: tokens.divider)),
                  ),
                  child: Row(
                    children: [
                      PhosphorIcon(PhosphorIconsRegular.listBullets,
                          size: 17, color: tokens.accent),
                      const SizedBox(width: 8),
                      Text(
                        'STORY · ${controller.imagePaths.length}',
                        style: tokens.labelStyle,
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: StorySearchField(
                              controller: _query,
                              focusNode: _focus,
                              tokens: tokens,
                              height: 30,
                              fontSize: 13.5,
                              matchCount: searching ? _matches().length : null,
                              onChanged: (_) {},
                              onSubmit: () => _step(1, fromStart: true),
                              onStep: _step,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: 'Close',
                        icon: const PhosphorIcon(PhosphorIconsRegular.x),
                        color: tokens.textSecondary,
                        iconSize: 18,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1100),
                      child: CaptionV2StoryList(
                        controller: controller,
                        tokens: tokens,
                        paths: controller.imagePaths,
                        query: _query.text,
                        scale: 1.4,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
