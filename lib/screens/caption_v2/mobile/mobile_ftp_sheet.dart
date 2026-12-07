import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_v2_controller.dart';
import 'mobile_design.dart';
import '../../../widgets/top_toast.dart';

/// Phone-only FTP batch sheet. Closing (Hide / ✕ / drag) does not cancel sends.
Future<void> showMobileFtpSheet(
  BuildContext context,
  CaptionV2Controller controller,
) {
  if (controller.ftpStoppedPending) {
    controller.acknowledgeFtpStopped();
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x9E050708), // rgba(5,7,8,.62)
    builder: (context) => _MobileFtpSheet(controller: controller),
  );
}

String _lastSixDigits(String path) {
  final stem = p.basenameWithoutExtension(path);
  final digits = stem.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) {
    return stem.length <= 6 ? stem : stem.substring(stem.length - 6);
  }
  return digits.length <= 6 ? digits : digits.substring(digits.length - 6);
}

class _MobileFtpSheet extends StatelessWidget {
  const _MobileFtpSheet({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final transmitting = controller.transmitting;
        final batch = controller.ftpSessionBatchPaths;
        final succeeded = controller.ftpSessionSucceededPaths.toSet();
        final active = controller.ftpPreviewPath;
        final queued = controller.ftpQueuedPaths.toSet();

        final rows = <_FtpRowData>[];
        if (transmitting) {
          for (final path in batch) {
            if (succeeded.contains(path)) {
              rows.add(_FtpRowData(path: path, kind: _FtpRowKind.sent));
            }
          }
          if (active != null &&
              active.isNotEmpty &&
              !succeeded.contains(active)) {
            rows.add(_FtpRowData(path: active, kind: _FtpRowKind.sending));
          }
          for (final path in controller.ftpQueuedPaths) {
            if (path == active) continue;
            rows.add(_FtpRowData(path: path, kind: _FtpRowKind.waiting));
          }
        } else {
          // Stopped / finished view of the last batch.
          for (final path in batch) {
            if (succeeded.contains(path)) {
              rows.add(_FtpRowData(path: path, kind: _FtpRowKind.sent));
            } else {
              rows.add(_FtpRowData(path: path, kind: _FtpRowKind.waiting));
            }
          }
        }

        // Prefer the succeeded list — live counters reset to 0 when the
        // session finishes, but the batch rows stay for this sheet.
        final sentFromRows = succeeded.length;
        final sentCount = transmitting
            ? (controller.ftpSessionDoneCount > sentFromRows
                ? controller.ftpSessionDoneCount
                : sentFromRows)
            : (controller.ftpStoppedSent > sentFromRows
                ? controller.ftpStoppedSent
                : sentFromRows);
        final totalCount = transmitting
            ? (controller.ftpBatchTotal > batch.length
                ? controller.ftpBatchTotal
                : batch.length)
            : (controller.ftpStoppedTotal > batch.length
                ? controller.ftpStoppedTotal
                : batch.length);
        final toGo = transmitting
            ? (queued.length +
                (active != null &&
                        active.isNotEmpty &&
                        !succeeded.contains(active)
                    ? 1
                    : 0))
            : controller.ftpStoppedRemainingPaths.length;
        final progress = totalCount <= 0
            ? 0.0
            : (sentCount / totalCount).clamp(0.0, 1.0);
        final profile = (controller.ftpSessionProfileLabel ??
                controller.ftpProfileName ??
                'FTP')
            .trim();
        final host = (controller.ftpSessionHost ?? '').trim();
        final remaining = controller.ftpStoppedRemainingPaths;
        final stoppedView = !transmitting && remaining.isNotEmpty;
        final completeView = !transmitting &&
            !stoppedView &&
            batch.isNotEmpty &&
            sentFromRows >= batch.length;

        return SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.86,
              ),
              child: Material(
                color: MobileDesign.chip,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(18),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 8),
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: MobileDesign.line2,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  stoppedView
                                      ? 'Stopped · $profile'
                                      : completeView
                                          ? 'Sent to $profile'
                                          : 'Sending to $profile',
                                  style: MobileDesign.textStyle(
                                    size: 16,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                if (host.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    host,
                                    style: MobileDesign.textStyle(
                                      size: 12,
                                      color: MobileDesign.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Material(
                            color: MobileDesign.hover,
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => Navigator.of(context).maybePop(),
                              child: const SizedBox(
                                width: 30,
                                height: 30,
                                child: Center(
                                  child: Icon(
                                    PhosphorIconsBold.x,
                                    size: 14,
                                    color: MobileDesign.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '$sentCount of $totalCount',
                                      style: MobileDesign.textStyle(
                                        size: 12,
                                        weight: FontWeight.w700,
                                        color: MobileDesign.text,
                                      ),
                                    ),
                                    TextSpan(
                                      text: ' sent',
                                      style: MobileDesign.textStyle(
                                        size: 12,
                                        weight: FontWeight.w600,
                                        color: MobileDesign.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '$toGo to go',
                                style: MobileDesign.textStyle(
                                  size: 12,
                                  weight: FontWeight.w600,
                                  color: MobileDesign.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: SizedBox(
                              height: 4,
                              child: Stack(
                                children: [
                                  const ColoredBox(
                                    color: MobileDesign.input,
                                    child: SizedBox.expand(),
                                  ),
                                  FractionallySizedBox(
                                    widthFactor: progress,
                                    child: const ColoredBox(
                                      color: MobileDesign.accentBright,
                                      child: SizedBox.expand(),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: rows.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                transmitting
                                    ? 'Nothing sending.'
                                    : 'No files in this batch.',
                                style: MobileDesign.textStyle(
                                  size: 13,
                                  color: MobileDesign.textSecondary,
                                ),
                              ),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              itemCount: rows.length,
                              itemBuilder: (context, index) {
                                final row = rows[index];
                                return _FtpFileRow(
                                  controller: controller,
                                  data: row,
                                  progress: row.kind == _FtpRowKind.sending
                                      ? (controller.ftpActiveProgress[
                                              row.path] ??
                                          controller.ftpFileProgress)
                                      : 0,
                                  showDivider: index < rows.length - 1,
                                  onRemove: transmitting &&
                                          row.kind == _FtpRowKind.waiting
                                      ? () => _removeWaiting(
                                            context,
                                            controller,
                                            row.path,
                                          )
                                      : null,
                                );
                              },
                            ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: stoppedView
                                ? _PrimaryButton(
                                    label:
                                        'Send remaining ${remaining.length}',
                                    onTap: () {
                                      Navigator.of(context).maybePop();
                                      unawaited(
                                        controller.transmitPaths(remaining),
                                      );
                                    },
                                  )
                                : _StopOutlineButton(
                                    onTap: transmitting
                                        ? () => unawaited(
                                              _confirmStop(
                                                context,
                                                controller,
                                              ),
                                            )
                                        : null,
                                  ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: Material(
                                color: MobileDesign.hover,
                                borderRadius: BorderRadius.circular(12),
                                child: InkWell(
                                  onTap: () =>
                                      Navigator.of(context).maybePop(),
                                  borderRadius: BorderRadius.circular(12),
                                  child: Center(
                                    child: Text(
                                      'Hide',
                                      style: MobileDesign.textStyle(
                                        size: 15,
                                        weight: FontWeight.w600,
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
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Text(
                        transmitting
                            ? 'Hiding keeps it sending. Tap ✕ to pull a photo that hasn\'t gone yet.'
                            : (stoppedView
                                ? 'Send remaining re-queues the photos that never reached the server.'
                                : ''),
                        style: MobileDesign.textStyle(
                          size: 11,
                          height: 15 / 11,
                          color: MobileDesign.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _removeWaiting(
    BuildContext context,
    CaptionV2Controller controller,
    String path,
  ) {
    final ok = controller.removeQueuedFtp(path);
    if (!ok || !context.mounted) return;
    final tag = _lastSixDigits(path);
    ScaffoldMessenger.of(context).showTopSnackBar(
      SnackBar(
        content: Text('Removed $tag from queue'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => controller.undoRemoveQueuedFtp(),
        ),
      ),
    );
  }
}

enum _FtpRowKind { sent, sending, waiting }

class _FtpRowData {
  const _FtpRowData({required this.path, required this.kind});
  final String path;
  final _FtpRowKind kind;
}

class _FtpFileRow extends StatelessWidget {
  const _FtpFileRow({
    required this.controller,
    required this.data,
    required this.progress,
    required this.showDivider,
    this.onRemove,
  });

  final CaptionV2Controller controller;
  final _FtpRowData data;
  final double progress;
  final bool showDivider;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final line = controller.ftpCaptionLineFor(data.path);
    final name = p.basenameWithoutExtension(data.path);
    final pct = (progress.clamp(0.0, 1.0) * 100).round();
    final tint = data.kind == _FtpRowKind.sending
        ? MobileDesign.accent.withValues(alpha: 0.08)
        : Colors.transparent;

    return Opacity(
      opacity: data.kind == _FtpRowKind.sent ? 0.70 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tint,
          border: showDivider
              ? const Border(
                  bottom: BorderSide(color: MobileDesign.line),
                )
              : null,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: OrientedFilePreview(
                      path: data.path,
                      version: controller.imageContentStamp(data.path),
                      fit: BoxFit.cover,
                      cacheWidth: 126,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MobileDesign.textStyle(
                          size: 12,
                          weight: FontWeight.w600,
                        ),
                      ),
                      if (line.body.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text.rich(
                          _captionSpan(line.body, line.verb),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                switch (data.kind) {
                  _FtpRowKind.sent => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          PhosphorIconsBold.check,
                          size: 14,
                          color: MobileDesign.ok,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Sent',
                          style: MobileDesign.textStyle(
                            size: 11,
                            weight: FontWeight.w600,
                            color: MobileDesign.ok,
                          ),
                        ),
                      ],
                    ),
                  _FtpRowKind.sending => SizedBox(
                      width: 56,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '$pct%',
                            style: MobileDesign.textStyle(
                              size: 11,
                              weight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: SizedBox(
                              width: 56,
                              height: 3,
                              child: Stack(
                                children: [
                                  const ColoredBox(
                                    color: MobileDesign.input,
                                    child: SizedBox.expand(),
                                  ),
                                  FractionallySizedBox(
                                    widthFactor: progress.clamp(0.0, 1.0),
                                    child: const ColoredBox(
                                      color: MobileDesign.accentBright,
                                      child: SizedBox.expand(),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  _FtpRowKind.waiting => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          onRemove == null ? 'Not sent' : 'Waiting',
                          style: MobileDesign.textStyle(
                            size: 11,
                            weight: FontWeight.w600,
                            color: MobileDesign.textMuted,
                          ),
                        ),
                        if (onRemove != null) ...[
                          const SizedBox(width: 8),
                          Material(
                            color: MobileDesign.hover,
                            borderRadius: BorderRadius.circular(8),
                            child: InkWell(
                              onTap: onRemove,
                              borderRadius: BorderRadius.circular(8),
                              child: const SizedBox(
                                width: 30,
                                height: 30,
                                child: Center(
                                  child: Icon(
                                    PhosphorIconsBold.x,
                                    size: 13,
                                    color: MobileDesign.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                },
              ],
            ),
          ),
        ),
      ),
    );
  }

  TextSpan _captionSpan(String body, String verb) {
    final base = MobileDesign.textStyle(
      size: 11,
      color: MobileDesign.textSecondary,
    );
    if (verb.isEmpty) return TextSpan(text: body, style: base);
    final index = body.toLowerCase().indexOf(verb.toLowerCase());
    if (index < 0) return TextSpan(text: body, style: base);
    return TextSpan(
      style: base,
      children: [
        TextSpan(text: body.substring(0, index)),
        TextSpan(
          text: body.substring(index, index + verb.length),
          style: base.copyWith(color: MobileDesign.warm),
        ),
        TextSpan(text: body.substring(index + verb.length)),
      ],
    );
  }
}

class _StopOutlineButton extends StatelessWidget {
  const _StopOutlineButton({this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Material(
        color: MobileDesign.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: MobileDesign.danger.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  PhosphorIconsFill.stopCircle,
                  size: 16,
                  color: onTap == null
                      ? MobileDesign.textMuted
                      : MobileDesign.danger,
                ),
                const SizedBox(width: 6),
                Text(
                  'Stop sending',
                  style: MobileDesign.textStyle(
                    size: 15,
                    weight: FontWeight.w600,
                    color: onTap == null
                        ? MobileDesign.textMuted
                        : MobileDesign.danger,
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

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFF243848),
                  Color(0xFF15242E),
                  Color(0xFF0E181F),
                ],
                stops: [0, 0.6, 1],
              ),
              border: Border.all(color: const Color(0xF24A7A96)),
              boxShadow: const [
                BoxShadow(color: Color(0x404A7A96), blurRadius: 18),
              ],
            ),
            child: Center(
              child: Text(
                label,
                style: MobileDesign.textStyle(
                  size: 15,
                  weight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _confirmStop(
  BuildContext context,
  CaptionV2Controller controller,
) async {
  final succeeded = controller.ftpSessionSucceededPaths.length;
  final waiting = controller.ftpQueuedPaths.length;
  final active = controller.ftpPreviewPath;
  final onWire = active != null &&
      active.isNotEmpty &&
      controller.ftpActiveProgress.containsKey(active);
  final notReached = waiting + (onWire ? 1 : 0);
  if (notReached <= 0) {
    Navigator.of(context).maybePop();
    return;
  }

  final action = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xB8050708), // rgba(5,7,8,.72)
    builder: (sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: MobileDesign.chip,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: MobileDesign.line2),
                ),
                child: Column(
                  children: [
                    Text(
                      'Stop sending?',
                      textAlign: TextAlign.center,
                      style: MobileDesign.textStyle(
                        size: 16,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$notReached photos haven\'t reached Getty yet.',
                      textAlign: TextAlign.center,
                      style: MobileDesign.textStyle(
                        size: 13,
                        height: 18 / 13,
                        color: MobileDesign.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _ConfirmBullet(
                      icon: PhosphorIconsBold.check,
                      iconColor: MobileDesign.ok,
                      text:
                          '$succeeded already sent stay sent',
                    ),
                    if (onWire)
                      _ConfirmBullet(
                        icon: PhosphorIconsBold.scissors,
                        iconColor: MobileDesign.gold,
                        text:
                            '${_lastSixDigits(active)} is cut off mid-upload, not delivered',
                      ),
                    _ConfirmBullet(
                      icon: PhosphorIconsBold.x,
                      iconColor: MobileDesign.textSecondary,
                      text: waiting == 1
                          ? '1 waiting won\'t be sent'
                          : '$waiting waiting won\'t be sent',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: Material(
                  color: const Color(0xFF3A1D1F),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: () => Navigator.of(sheetContext).pop('stop'),
                    borderRadius: BorderRadius.circular(14),
                    child: Ink(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: MobileDesign.danger.withValues(alpha: 0.50),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          'Stop sending',
                          style: MobileDesign.textStyle(
                            size: 16,
                            weight: FontWeight.w600,
                            color: MobileDesign.danger,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: Material(
                  color: MobileDesign.chip,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: () => Navigator.of(sheetContext).pop('keep'),
                    borderRadius: BorderRadius.circular(14),
                    child: Center(
                      child: Text(
                        'Keep sending',
                        style: MobileDesign.textStyle(
                          size: 16,
                          weight: FontWeight.w600,
                        ),
                      ),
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

  if (!context.mounted || action != 'stop') return;
  final notSent = notReached;
  controller.cancelFtp();
  Navigator.of(context).maybePop(); // close the FTP sheet
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showTopSnackBar(
    SnackBar(
      content: Text('Stopped. $notSent not sent'),
      behavior: SnackBarBehavior.floating,
      action: SnackBarAction(
        label: 'Send them',
        onPressed: () {
          final paths = List<String>.from(
            controller.ftpStoppedRemainingPaths,
          );
          if (paths.isEmpty) return;
          controller.acknowledgeFtpStopped();
          unawaited(controller.transmitPaths(paths));
        },
      ),
    ),
  );
}

class _ConfirmBullet extends StatelessWidget {
  const _ConfirmBullet({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final IconData icon;
  final Color iconColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Row(
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: MobileDesign.textStyle(
                size: 12.5,
                color: MobileDesign.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
