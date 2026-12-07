import 'package:flutter/material.dart';

import '../../../theme/ff_tokens.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_v2_controller.dart';
import '../data/ftp_history.dart';
import 'package:phosphor_icons/phosphor_icons.dart';
import '../../../widgets/top_toast.dart';

Future<void> showFtpHistoryDialog(
  BuildContext context,
  CaptionV2Controller controller,
) {
  final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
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
      return Center(
        child: Material(
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(FfTokens.radiusWindow),
                border: Border.all(color: tokens.divider),
              ),
              child: _FtpHistorySheet(
                controller: controller,
                entries: entries,
                tokens: tokens,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _FtpHistorySheet extends StatefulWidget {
  const _FtpHistorySheet({
    required this.controller,
    required this.entries,
    required this.tokens,
  });

  final CaptionV2Controller controller;
  final List<FtpHistoryEntry> entries;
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
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final rows = _collapse(widget.entries);
    final profiles = _profiles(widget.entries);
    final sent = widget.entries.where((e) => e.success).length;
    final failed = widget.entries.length - sent;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 8, 14),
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
                onPressed: () => Navigator.of(context).pop(),
                icon: PhosphorIcon(
                  PhosphorIconsRegular.x,
                  size: 18,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: tokens.divider),
        Flexible(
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
                    return _HistoryRow(
                      row: rows[index],
                      tokens: tokens,
                      showProfile: profiles.length > 1,
                      enlarged: _openIndex == index,
                      onThumbTap: () => setState(() {
                        _openIndex = _openIndex == index ? null : index;
                      }),
                      onOpen: () => _focusEntry(rows[index].entry),
                    );
                  },
                ),
        ),
        if (rows.isNotEmpty) ...[
          Divider(height: 1, color: tokens.divider),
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
    required this.tokens,
    required this.showProfile,
    required this.enlarged,
    required this.onThumbTap,
    required this.onOpen,
  });

  final _Row row;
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
    final clock = TimeOfDay.fromDateTime(entry.at).format(context);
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
                width: 64,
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
