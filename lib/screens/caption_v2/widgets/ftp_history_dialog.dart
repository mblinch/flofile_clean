import 'package:flutter/material.dart';

import '../../../theme/ff_panel.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_v2_controller.dart';
import '../data/ftp_history.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import '../../../widgets/top_toast.dart';

/// The floating history window, while it is open (desktop only).
OverlayEntry? _ftpHistoryWindow;

/// Where the user last left the window, kept while the app runs.
Offset? _ftpHistoryWindowOrigin;
Size _ftpHistoryWindowSize = const Size(520, 640);

void _closeFtpHistoryWindow() {
  _ftpHistoryWindow?.remove();
  _ftpHistoryWindow = null;
}

Future<void> showFtpHistoryDialog(
  BuildContext context,
  CaptionV2Controller controller,
) {
  final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
  final platform = Theme.of(context).platform;
  final desktop = platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (desktop && overlay != null && MediaQuery.sizeOf(context).width >= 700) {
    // Desktop: a window that floats over the app. It can be dragged by its
    // title bar and resized, and the app behind stays usable. Pressing the
    // history button again closes it.
    if (_ftpHistoryWindow != null) {
      _closeFtpHistoryWindow();
      return Future<void>.value();
    }
    final entry = OverlayEntry(
      builder: (context) => _FtpHistoryWindow(
        controller: controller,
        tokens: tokens,
      ),
    );
    _ftpHistoryWindow = entry;
    overlay.insert(entry);
    return Future<void>.value();
  }
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (context) {
      final entries = ftpHistoryForSession(
        controller.ftpHistory,
        sessionId: controller.ftpSessionId,
        sessionStartedAt: controller.ftpSessionStartedAt,
        imagePaths: controller.imagePaths.toSet(),
      );
      final earlier = ftpHistoryEarlier(
        controller.ftpHistory,
        sessionId: controller.ftpSessionId,
        sessionStartedAt: controller.ftpSessionStartedAt,
        imagePaths: controller.imagePaths.toSet(),
      );
      return Center(
        child: Material(
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
            // Frosted glass, same recipe as the app's other glass windows.
            child: FfPanel(
              color: tokens.bg,
              radius: FfTokens.radiusCard,
              child: _FtpHistorySheet(
                controller: controller,
                entries: entries,
                earlier: earlier,
                tokens: tokens,
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Movable, resizable FTP history window (desktop).
class _FtpHistoryWindow extends StatefulWidget {
  const _FtpHistoryWindow({required this.controller, required this.tokens});

  final CaptionV2Controller controller;
  final FfTokens tokens;

  @override
  State<_FtpHistoryWindow> createState() => _FtpHistoryWindowState();
}

class _FtpHistoryWindowState extends State<_FtpHistoryWindow> {
  static const _minSize = Size(340, 260);
  static const _grip = 10.0;

  Offset? _origin = _ftpHistoryWindowOrigin;
  Size _size = _ftpHistoryWindowSize;

  void _move(Offset delta) {
    setState(() => _origin = (_origin ?? Offset.zero) + delta);
    _ftpHistoryWindowOrigin = _origin;
  }

  void _resize(Offset delta, Size screen) {
    final origin = _origin ?? Offset.zero;
    setState(() {
      _size = Size(
        (_size.width + delta.dx)
            .clamp(_minSize.width, screen.width - origin.dx)
            .toDouble(),
        (_size.height + delta.dy)
            .clamp(_minSize.height, screen.height - origin.dy)
            .toDouble(),
      );
    });
    _ftpHistoryWindowSize = _size;
  }

  Widget _edge({
    required MouseCursor cursor,
    required Offset Function(Offset) pick,
    required Size screen,
    double? left,
    double? top,
    double? right,
    double? bottom,
    double? width,
    double? height,
  }) {
    return Positioned(
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      width: width,
      height: height,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) => _resize(pick(d.delta), screen),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    // Fit the window to the screen, and keep its title bar reachable.
    final size = Size(
      _size.width.clamp(_minSize.width, screen.width).toDouble(),
      _size.height.clamp(_minSize.height, screen.height).toDouble(),
    );
    final wanted = _origin ??
        Offset(
          (screen.width - size.width) / 2,
          (screen.height - size.height) / 2,
        );
    final origin = Offset(
      wanted.dx.clamp(80 - size.width, screen.width - 80).toDouble(),
      wanted.dy.clamp(0, screen.height - 48).toDouble(),
    );
    _origin = origin;
    final controller = widget.controller;
    return Stack(
      children: [
        Positioned(
          left: origin.dx,
          top: origin.dy,
          width: size.width,
          height: size.height,
          child: Material(
            color: Colors.transparent,
            child: Stack(
              children: [
                Positioned.fill(
                  child: FfPanel(
                    color: widget.tokens.bg,
                    radius: FfTokens.radiusCard,
                    // Rebuilds as uploads finish, so the list stays live.
                    child: ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) {
                        final paths = controller.imagePaths.toSet();
                        return _FtpHistorySheet(
                          controller: controller,
                          entries: ftpHistoryForSession(
                            controller.ftpHistory,
                            sessionId: controller.ftpSessionId,
                            sessionStartedAt: controller.ftpSessionStartedAt,
                            imagePaths: paths,
                          ),
                          earlier: ftpHistoryEarlier(
                            controller.ftpHistory,
                            sessionId: controller.ftpSessionId,
                            sessionStartedAt: controller.ftpSessionStartedAt,
                            imagePaths: paths,
                          ),
                          tokens: widget.tokens,
                          onClose: _closeFtpHistoryWindow,
                          onDrag: _move,
                        );
                      },
                    ),
                  ),
                ),
                _edge(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  pick: (d) => Offset(d.dx, 0),
                  screen: screen,
                  top: 48,
                  right: 0,
                  bottom: _grip * 2,
                  width: _grip * 0.6,
                ),
                _edge(
                  cursor: SystemMouseCursors.resizeUpDown,
                  pick: (d) => Offset(0, d.dy),
                  screen: screen,
                  left: 0,
                  right: _grip * 2,
                  bottom: 0,
                  height: _grip * 0.6,
                ),
                _edge(
                  cursor: SystemMouseCursors.resizeUpLeftDownRight,
                  pick: (d) => d,
                  screen: screen,
                  right: 0,
                  bottom: 0,
                  width: _grip * 2,
                  height: _grip * 2,
                ),
                // Corner grip marks.
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: IgnorePointer(
                    child: PhosphorIcon(
                      PhosphorIconsRegular.arrowsOutSimple,
                      size: 11,
                      color: widget.tokens.textTertiary,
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
}

class _FtpHistorySheet extends StatefulWidget {
  const _FtpHistorySheet({
    required this.controller,
    required this.entries,
    this.earlier = const [],
    required this.tokens,
    this.onClose,
    this.onDrag,
  });

  /// Set when shown as a floating window: closes it (the dialog pops its
  /// route instead).
  final VoidCallback? onClose;

  /// Set when shown as a floating window: dragging the title bar moves it.
  final ValueChanged<Offset>? onDrag;

  final CaptionV2Controller controller;

  /// This session's uploads.
  final List<FtpHistoryEntry> entries;

  /// Uploads of this folder's photos from earlier sessions.
  final List<FtpHistoryEntry> earlier;
  final FfTokens tokens;

  @override
  State<_FtpHistorySheet> createState() => _FtpHistorySheetState();
}

class _FtpHistorySheetState extends State<_FtpHistorySheet> {
  int? _openIndex;

  void _focusEntry(FtpHistoryEntry entry) {
    final index = widget.controller.imagePaths.indexOf(entry.path);
    if (index < 0) {
      ScaffoldMessenger.of(context).showTopSnackBar(
        const SnackBar(content: Text('That image is not in this session')),
      );
      return;
    }
    widget.controller.goToIndex(index);
    // The floating window stays open; the dialog closes.
    if (widget.onClose == null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final sessionRows = _collapse(widget.entries);
    final earlierRows = _collapse(widget.earlier);
    // This session first, then an "Earlier" heading and older uploads.
    final rows = <_Row?>[
      ...sessionRows,
      if (earlierRows.isNotEmpty) null,
      ...earlierRows,
    ];
    final all = [...widget.entries, ...widget.earlier];
    final profiles = _profiles(all);
    // Photos sent, not uploads: a re-send is still one photo, so this
    // matches the dock's "sent" count.
    final sent = {
      for (final e in all)
        if (e.success) e.path,
    }.length;
    final failed = all.where((e) => !e.success).length;
    final windowed = widget.onDrag != null;
    return Column(
      mainAxisSize: windowed ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Glass title bar: a faint white wash over the panel. In the
        // floating window it is also the handle to drag the window by.
        _DragHandle(
          onDrag: widget.onDrag,
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 14, 8, 14),
            decoration: BoxDecoration(
              color: ffAdapt(Colors.white).withValues(alpha: 0.035),
              border: Border(
                bottom: BorderSide(
                  color: ffAdapt(Colors.white).withValues(alpha: 0.07),
                ),
              ),
            ),
            child: Row(
              children: [
                const _FtpRocket(size: 26),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('FTP history', style: tokens.labelStyle),
                      if (rows.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _CountPill(
                              label: '$sent sent',
                              color: FfTokens.sessionOk,
                              tokens: tokens,
                            ),
                            if (failed > 0)
                              _CountPill(
                                label: '$failed failed',
                                color: FfTokens.danger,
                                tokens: tokens,
                              ),
                            if (profiles.length == 1)
                              Text(
                                'to ${profiles.first}',
                                style: tokens.microStyle,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed:
                      widget.onClose ?? () => Navigator.of(context).pop(),
                  icon: PhosphorIcon(
                    PhosphorIconsRegular.x,
                    size: 18,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
        Flexible(
          fit: windowed ? FlexFit.tight : FlexFit.loose,
          child: rows.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const _FtpRocket(size: 72),
                      const SizedBox(height: 14),
                      Text('No uploads yet', style: tokens.labelStyle),
                      const SizedBox(height: 4),
                      Text(
                        'Photos you FTP in this session show up here.',
                        textAlign: TextAlign.center,
                        style: tokens.metaStyle,
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    if (row == null) {
                      return Padding(
                        padding: EdgeInsets.fromLTRB(
                          10,
                          sessionRows.isEmpty ? 6 : 14,
                          10,
                          6,
                        ),
                        child: Text(
                          'EARLIER SESSIONS',
                          style: tokens.microStyle.copyWith(
                            color: tokens.textTertiary,
                            letterSpacing: 0.8,
                          ),
                        ),
                      );
                    }
                    return _HistoryRow(
                      row: row,
                      showDate: index > sessionRows.length,
                      tokens: tokens,
                      showProfile: profiles.length > 1,
                      enlarged: _openIndex == index,
                      onThumbTap: () => setState(() {
                        _openIndex = _openIndex == index ? null : index;
                      }),
                      onOpen: () => _focusEntry(row.entry),
                    );
                  },
                ),
        ),
        if (rows.isNotEmpty) ...[
          Divider(
            height: 1,
            color: ffAdapt(Colors.white).withValues(alpha: 0.07),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
            child: Text(
              'Click a thumbnail to enlarge · double-click a row to open it',
              style: tokens.microStyle.copyWith(color: tokens.textTertiary),
            ),
          ),
        ],
      ],
    );
  }
}

/// The title bar as a drag handle. With no [onDrag] it is just [child].
class _DragHandle extends StatelessWidget {
  const _DragHandle({required this.onDrag, required this.child});

  final ValueChanged<Offset>? onDrag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final onDrag = this.onDrag;
    if (onDrag == null) return child;
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (d) => onDrag(d.delta),
        child: child,
      ),
    );
  }
}

/// One history row: an upload, plus how many times in a row the same file
/// went out with the same result (re-sends collapse to "×2").
class _Row {
  _Row(this.entry);

  final FtpHistoryEntry entry;
  int count = 1;
}

List<_Row> _collapse(List<FtpHistoryEntry> entries) {
  final rows = <_Row>[];
  for (final e in entries) {
    final last = rows.isEmpty ? null : rows.last.entry;
    if (last != null &&
        last.path == e.path &&
        last.success == e.success &&
        last.profile == e.profile) {
      rows.last.count++;
    } else {
      rows.add(_Row(e));
    }
  }
  return rows;
}

Set<String> _profiles(List<FtpHistoryEntry> entries) => {
      for (final e in entries)
        if (e.profile.trim().isNotEmpty) e.profile.trim(),
    };

class _CountPill extends StatelessWidget {
  const _CountPill({
    required this.label,
    required this.color,
    required this.tokens,
  });

  final String label;
  final Color color;
  final FfTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Text(label, style: tokens.microStyle.copyWith(color: color)),
    );
  }
}

/// The launch-screen rocket, small, for the FTP history.
class _FtpRocket extends StatelessWidget {
  const _FtpRocket({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Image.asset(
        'assets/images/loading_rocket.png',
        width: size,
        height: size * 1224 / 1024,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

class _HistoryRow extends StatefulWidget {
  const _HistoryRow({
    required this.row,
    this.showDate = false,
    required this.tokens,
    required this.showProfile,
    required this.enlarged,
    required this.onThumbTap,
    required this.onOpen,
  });

  final _Row row;

  /// Earlier-session rows show the day as well as the time.
  final bool showDate;
  final FfTokens tokens;
  final bool showProfile;
  final bool enlarged;
  final VoidCallback onThumbTap;
  final VoidCallback onOpen;

  @override
  State<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends State<_HistoryRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final entry = widget.row.entry;
    final enlarged = widget.enlarged;
    final ok = entry.success;
    final statusColor = ok ? FfTokens.sessionOk : FfTokens.danger;
    final time = TimeOfDay.fromDateTime(entry.at).format(context);
    final clock = widget.showDate
        ? '${MaterialLocalizations.of(context).formatShortMonthDay(entry.at)} · $time'
        : time;
    final error = (entry.error ?? '').trim();
    final subtitle = [
      if (!ok) error.isNotEmpty ? error : 'Upload failed',
      if (widget.showProfile && entry.profile.isNotEmpty) entry.profile,
    ].join(' · ');
    final thumbWidth = enlarged ? 300.0 : 72.0;
    final thumbHeight = enlarged ? 200.0 : 48.0;

    final thumb = MouseRegion(
      cursor: SystemMouseCursors.zoomIn,
      child: GestureDetector(
        onTap: widget.onThumbTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: thumbWidth,
          height: thumbHeight,
          decoration: BoxDecoration(
            color: tokens.sunken,
            borderRadius: BorderRadius.circular(6),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (entry.path.isNotEmpty)
                OrientedFilePreview(
                  path: entry.path,
                  // Whole frame, never cropped; portraits get side bars.
                  fit: BoxFit.contain,
                  cacheWidth: enlarged ? 900 : 216,
                  filterQuality: FilterQuality.medium,
                ),
              Positioned(
                right: 3,
                bottom: 3,
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: tokens.surface, width: 1.5),
                  ),
                  child: Icon(
                    ok ? PhosphorIconsBold.check : PhosphorIconsBold.x,
                    size: 9,
                    color: tokens.surface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: _hover || enlarged ? tokens.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            crossAxisAlignment:
                enlarged ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              thumb,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                tokens.metaStyle.copyWith(color: tokens.text),
                          ),
                        ),
                        if (widget.row.count > 1) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Sent ${widget.row.count} times in a row',
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.badgeFill,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '×${widget.row.count}',
                                style: tokens.microStyle,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.microStyle.copyWith(
                          color: ok ? tokens.textSecondary : FfTokens.danger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: widget.showDate ? 122 : 64,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 120),
                  child: _hover
                      ? Align(
                          key: const ValueKey('open'),
                          alignment: Alignment.centerRight,
                          child: IconButton(
                            tooltip: 'Go to photo',
                            visualDensity: VisualDensity.compact,
                            onPressed: widget.onOpen,
                            icon: PhosphorIcon(
                              PhosphorIconsRegular.arrowSquareOut,
                              size: 16,
                              color: tokens.text,
                            ),
                          ),
                        )
                      : Text(
                          clock,
                          key: const ValueKey('time'),
                          textAlign: TextAlign.right,
                          style: tokens.monoMetaStyle,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
