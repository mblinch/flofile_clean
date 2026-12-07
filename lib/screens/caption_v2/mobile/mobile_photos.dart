import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/preferences_service.dart';
import '../../../services/share_session_photos.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_v2_controller.dart';
import '../layout/caption_v2_photo_actions.dart';
import 'mobile_design.dart';
import '../../../widgets/top_toast.dart';

enum _PhotoView { notSent, sent, all }

enum _SortKey { time, filename }

enum _ConfirmAction { share, delete, ftp }

/// Phone photo grid — layout from `design/mobile/screens/Mobile Photo Grid.html`.
class MobilePhotosPage extends StatefulWidget {
  const MobilePhotosPage({
    super.key,
    required this.controller,
    this.onBack,
    this.onEdit,
    this.title,
    this.scrollToPath,
  });

  final CaptionV2Controller controller;
  final VoidCallback? onBack;
  /// Opens the photo editor for the current frame (caller usually pops first).
  final VoidCallback? onEdit;
  final String? title;
  /// When set, scrolls the grid so this path is visible on open.
  final String? scrollToPath;

  static Future<void> open(
    BuildContext context, {
    required CaptionV2Controller controller,
    VoidCallback? onEdit,
    String? scrollToPath,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobilePhotosPage(
          controller: controller,
          onEdit: onEdit,
          scrollToPath: scrollToPath,
        ),
      ),
    );
  }

  @override
  State<MobilePhotosPage> createState() => _MobilePhotosPageState();
}

class _MobilePhotosPageState extends State<MobilePhotosPage> {
  _PhotoView _view = _PhotoView.notSent;
  _SortKey _sortKey = _SortKey.time;
  bool _sortAsc = true;
  bool _selecting = false;
  /// 5 → 4 → 3 → 2 columns (left of slider = small / more columns).
  int _cols = 3;
  bool _sortMenuOpen = false;
  double _pinchStartCols = 3;
  String? _lastTapPath;
  DateTime? _lastTapAt;
  final ScrollController _gridScroll = ScrollController();
  bool _didScrollToTarget = false;

  final Map<String, DateTime> _mtimeCache = {};
  static const _doubleTapWindow = Duration(milliseconds: 280);

  CaptionV2Controller get c => widget.controller;

  @override
  void dispose() {
    _gridScroll.dispose();
    super.dispose();
  }

  void _maybeScrollToTarget(List<String> filtered, double tileH) {
    if (_didScrollToTarget) return;
    final target = widget.scrollToPath ?? c.currentPath;
    if (target == null) return;
    final index = filtered.indexOf(target);
    if (index < 0) return;
    _didScrollToTarget = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_gridScroll.hasClients) return;
      final row = index ~/ _cols;
      final offset = (row * (tileH + 6)).clamp(
        0.0,
        _gridScroll.position.maxScrollExtent,
      );
      _gridScroll.jumpTo(offset);
    });
  }

  DateTime _mtime(String path) {
    final cached = _mtimeCache[path];
    if (cached != null) return cached;
    try {
      final t = File(path).lastModifiedSync();
      _mtimeCache[path] = t;
      return t;
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  bool _isCaptioned(String path) =>
      c.captionedImages.contains(path) || c.savedImages.contains(path);

  bool _isSent(String path) => c.sentImages.contains(path);

  List<String> _sortedFiltered() {
    final all = [...c.imagePaths];
    all.sort((a, b) {
      int cmp;
      if (_sortKey == _SortKey.filename) {
        cmp = p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase());
      } else {
        cmp = _mtime(a).compareTo(_mtime(b));
      }
      return _sortAsc ? cmp : -cmp;
    });
    return all.where((path) {
      switch (_view) {
        case _PhotoView.notSent:
          return !_isSent(path);
        case _PhotoView.sent:
          return _isSent(path);
        case _PhotoView.all:
          return true;
      }
    }).toList(growable: false);
  }

  void _toggleSelecting() {
    setState(() {
      _selecting = !_selecting;
      _sortMenuOpen = false;
      if (!_selecting) {
        c.clearSelectedImagePaths();
      }
    });
  }

  void _enterSelectWith(String path) {
    setState(() {
      _selecting = true;
      _sortMenuOpen = false;
    });
    c.setSelectedImagePaths({path});
    HapticFeedback.selectionClick();
  }

  void _togglePathSelected(String path) {
    final next = {...c.selectedImagePaths};
    if (next.contains(path)) {
      next.remove(path);
    } else {
      next.add(path);
    }
    c.setSelectedImagePaths(next);
  }

  void _toggleAllNone(List<String> visible) {
    final selected = c.selectedImagePaths;
    final allPicked =
        visible.isNotEmpty && visible.every(selected.contains);
    if (allPicked) {
      c.clearSelectedImagePaths();
    } else {
      c.setSelectedImagePaths(visible);
    }
  }

  void _setCols(int cols) {
    final next = cols.clamp(2, 5);
    if (next == _cols) return;
    setState(() => _cols = next);
  }

  Future<String> _ftpDestinationLine() async {
    final name = (c.ftpProfileName ?? '').trim();
    var host = '';
    try {
      final prefs = await PreferencesService.getInstance();
      final profiles = await prefs.getFtpProfiles();
      final key = name.isNotEmpty
          ? name
          : (await prefs.getCurrentFtpProfile() ?? '');
      final data = profiles[key];
      host = (data?['host']?.toString() ?? '').trim();
    } catch (_) {}
    if (name.isNotEmpty && host.isNotEmpty) return 'Sends to $name · $host';
    if (name.isNotEmpty) return 'Sends to $name · FTP';
    if (host.isNotEmpty) return 'Sends to FTP · $host';
    return 'Sends to ${c.destinationLabel}';
  }

  Future<void> _confirmAndRun({
    required _ConfirmAction action,
    required List<String> paths,
    required BuildContext buttonContext,
  }) async {
    if (paths.isEmpty) return;
    final n = paths.length;
    final plural = n == 1 ? 'photo' : 'photos';

    String title;
    String message;
    String confirmLabel;
    var danger = false;
    Widget? warning;
    List<Color>? confirmGradient;
    Color? confirmFg;
    Color? confirmBorder;
    Color? confirmBg;

    switch (action) {
      case _ConfirmAction.ftp:
        title = 'FTP $n $plural?';
        message = await _ftpDestinationLine();
        confirmLabel = 'Send $n';
        confirmGradient = const [
          Color(0xFF243848),
          Color(0xFF15242E),
          Color(0xFF0E181F),
        ];
        confirmFg = Colors.white;
        confirmBorder = const Color(0xF24A7A96);
        final noCap = paths.where((path) => !_isCaptioned(path)).length;
        if (noCap > 0) {
          warning = _FtpCaptionWarning(count: noCap);
        }
      case _ConfirmAction.delete:
        title = 'Delete $n $plural?';
        message =
            'Removes them from this session. Originals stay in your Camera Roll.';
        confirmLabel = 'Delete';
        danger = true;
        confirmBg = const Color(0x1FF07167);
        confirmBorder = const Color(0x73F07167);
        confirmFg = MobileDesign.danger;
      case _ConfirmAction.share:
        title = 'Share $n $plural?';
        message = 'Opens the iOS share sheet with captions embedded.';
        confirmLabel = 'Share';
        confirmGradient = const [
          Color(0xFF243848),
          Color(0xFF15242E),
          Color(0xFF0E181F),
        ];
        confirmFg = Colors.white;
        confirmBorder = const Color(0xF24A7A96);
    }

    if (!mounted) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x99050708),
      isScrollControlled: true,
      builder: (sheetContext) {
        return _ConfirmSheet(
          title: title,
          message: message,
          confirmLabel: confirmLabel,
          warning: warning,
          confirmGradient: confirmGradient,
          confirmBg: confirmBg,
          confirmFg: confirmFg,
          confirmBorder: confirmBorder,
          danger: danger,
        );
      },
    );
    if (ok != true || !mounted) return;

    setState(() {
      _selecting = false;
      _sortMenuOpen = false;
    });
    c.clearSelectedImagePaths();

    switch (action) {
      case _ConfirmAction.ftp:
        await c.transmitPaths(paths);
      case _ConfirmAction.delete:
        await c.deleteImages(paths);
      case _ConfirmAction.share:
        final shared = await shareSessionPhotos(buttonContext, paths);
        if (!mounted || shared) return;
        ScaffoldMessenger.of(context).showTopSnackBar(
          const SnackBar(
            content: Text('Nothing to share'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _onAction({
    required _ConfirmAction action,
    required BuildContext buttonContext,
    required List<String> visible,
  }) async {
    if (!_selecting) {
      setState(() {
        _selecting = true;
        _sortMenuOpen = false;
      });
      return;
    }

    final selected = c.orderedSelectedImagePaths
        .where(visible.contains)
        .toList(growable: false);
    if (selected.isEmpty) return;
    await _confirmAndRun(
      action: action,
      paths: selected,
      buttonContext: buttonContext,
    );
  }

  void _selectPhoto(String path) {
    final index = c.imagePaths.indexOf(path);
    if (index >= 0) c.goToIndex(index);
  }

  void _returnToCaption([String? path]) {
    if (path != null) _selectPhoto(path);
    if (widget.onBack != null) {
      widget.onBack!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  /// Immediate single-tap; second tap within [_doubleTapWindow] opens caption.
  /// Avoids GestureDetector's onDoubleTap delay on the first tap.
  void _handleTileTap(String path) {
    if (_sortMenuOpen) {
      setState(() => _sortMenuOpen = false);
      return;
    }
    if (_selecting) {
      _togglePathSelected(path);
      return;
    }
    final now = DateTime.now();
    final isDouble = _lastTapPath == path &&
        _lastTapAt != null &&
        now.difference(_lastTapAt!) < _doubleTapWindow;
    _lastTapPath = path;
    _lastTapAt = now;
    if (isDouble) {
      _lastTapPath = null;
      _lastTapAt = null;
      _returnToCaption(path);
      return;
    }
    _selectPhoto(path);
  }

  Future<void> _openIptc() async {
    final path = c.currentPath;
    if (path == null) return;
    await showCaptionV2MetadataEditor(context, c, path);
  }

  void _openEdit() {
    if (c.currentPath == null) return;
    widget.onEdit?.call();
    _returnToCaption();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final filtered = _sortedFiltered();
        final selected = c.selectedImagePaths;
        final selectedCount = selected.length;
        final allVisibleSelected = filtered.isNotEmpty &&
            filtered.every(selected.contains);
        final notSentCount =
            c.imagePaths.where((path) => !_isSent(path)).length;
        final sentCount = c.imagePaths.where(_isSent).length;
        final allCount = c.imagePaths.length;
        final ftpBusy = c.transmitting || c.ftpActiveProgress.isNotEmpty;
        void goBack() {
          final back = widget.onBack;
          if (back != null) {
            back();
            return;
          }
          Navigator.of(context).maybePop();
        }

        return Scaffold(
          backgroundColor: MobileDesign.bg,
          body: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MobileSafeHeader(
                    height: 40,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4, right: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          _TextChromeButton(
                            label: '< Back',
                            large: true,
                            onTap: goBack,
                          ),
                          const Spacer(),
                          if (ftpBusy) ...[
                            _FtpHeaderProgress(
                              progress: c.transmitProgress,
                              batchIndex: c.ftpBatchIndex,
                              batchTotal: c.ftpBatchTotal,
                            ),
                            const SizedBox(width: 4),
                          ],
                          if (_selecting) ...[
                            _TextChromeButton(
                              label: allVisibleSelected ? 'None' : 'All',
                              onTap: () => _toggleAllNone(filtered),
                            ),
                          ],
                          _TextChromeButton(
                            label: _selecting ? 'Done' : 'Select',
                            on: _selecting,
                            large: true,
                            onTap: _toggleSelecting,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                    child: Row(
                      children: [
                        _SortControl(
                          sortKey: _sortKey,
                          sortAsc: _sortAsc,
                          menuOpen: _sortMenuOpen,
                          onToggleMenu: () => setState(
                            () => _sortMenuOpen = !_sortMenuOpen,
                          ),
                          onToggleDir: () => setState(() {
                            _sortAsc = !_sortAsc;
                            _sortMenuOpen = false;
                          }),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Row(
                            children: [
                              Expanded(
                                child: _ViewChip(
                                  label: 'Not sent',
                                  count: notSentCount,
                                  selected: _view == _PhotoView.notSent,
                                  onTap: () => setState(() {
                                    _view = _PhotoView.notSent;
                                    _sortMenuOpen = false;
                                  }),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: _ViewChip(
                                  label: 'Sent',
                                  count: sentCount,
                                  selected: _view == _PhotoView.sent,
                                  onTap: () => setState(() {
                                    _view = _PhotoView.sent;
                                    _sortMenuOpen = false;
                                  }),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: _ViewChip(
                                  label: 'All',
                                  count: allCount,
                                  selected: _view == _PhotoView.all,
                                  onTap: () => setState(() {
                                    _view = _PhotoView.all;
                                    _sortMenuOpen = false;
                                  }),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: Row(
                      children: [
                        const Icon(
                          PhosphorIconsRegular.dotsNine,
                          size: 15,
                          color: MobileDesign.textMuted,
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 4,
                              activeTrackColor: MobileDesign.accent,
                              inactiveTrackColor: MobileDesign.input,
                              thumbColor: MobileDesign.text,
                              overlayColor: MobileDesign.accent
                                  .withValues(alpha: 0.18),
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 10,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 16,
                              ),
                              trackShape: const RoundedRectSliderTrackShape(),
                            ),
                            child: Slider(
                              // Left = small (5 cols) → right = large (2 cols).
                              value: (7 - _cols).toDouble(),
                              min: 2,
                              max: 5,
                              divisions: 3,
                              onChanged: (v) => _setCols(7 - v.round()),
                            ),
                          ),
                        ),
                        const Icon(
                          PhosphorIconsRegular.square,
                          size: 15,
                          color: MobileDesign.textMuted,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onScaleStart: (_) => _pinchStartCols = _cols.toDouble(),
                      onScaleUpdate: (details) {
                        if (details.pointerCount < 2) return;
                        // Pinch out → larger tiles (fewer cols).
                        final next =
                            (_pinchStartCols / details.scale).round();
                        _setCols(next);
                      },
                      onTap: _sortMenuOpen
                          ? () => setState(() => _sortMenuOpen = false)
                          : null,
                      child: filtered.isEmpty
                          ? _EmptyState(view: _view)
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                const padH = 24.0;
                                const gap = 6.0;
                                final cross = constraints.maxWidth - padH;
                                final cellW =
                                    (cross - gap * (_cols - 1)) / _cols;
                                final tileH = 17 + (cellW - 10) + 17;
                                final aspect = cellW / tileH;
                                final cacheW =
                                    ((cellW * MediaQuery.devicePixelRatioOf(
                                              context,
                                            ))
                                            .round())
                                        .clamp(120, 720);
                                _maybeScrollToTarget(filtered, tileH);
                                return GridView.builder(
                                  controller: _gridScroll,
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    12,
                                    12,
                                  ),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: _cols,
                                    mainAxisSpacing: gap,
                                    crossAxisSpacing: gap,
                                    childAspectRatio: aspect,
                                  ),
                                  itemCount: filtered.length,
                                  itemBuilder: (context, i) {
                                    final path = filtered[i];
                                    return _SlideMountTile(
                                      path: path,
                                      cols: _cols,
                                      cacheWidth: cacheW,
                                      version: c.imageContentStamp(path),
                                      selecting: _selecting,
                                      selected: selected.contains(path),
                                      current: path == c.currentPath &&
                                          !_selecting,
                                      captioned: _isCaptioned(path),
                                      onFile: c.isOnFile(path),
                                      fromCard: c.isFromCard(path),
                                      sent: _isSent(path),
                                      uploadProgress:
                                          c.ftpActiveProgress[path],
                                      onTap: () => _handleTileTap(path),
                                      onLongPress: () =>
                                          _enterSelectWith(path),
                                    );
                                  },
                                );
                              },
                            ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: const BoxDecoration(
                      border: Border(
                        top: BorderSide(color: MobileDesign.line),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: Builder(
                          builder: (buttonContext) {
                            final picking = _selecting && selectedCount > 0;
                            final dimActions = !_selecting || !picking;
                            final hasCurrent = c.currentPath != null;
                            final canEdit =
                                hasCurrent && widget.onEdit != null;
                            final hidePhotoTools = selectedCount > 1;
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!hidePhotoTools) ...[
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _ActionButton(
                                          icon: PhosphorIconsRegular.crop,
                                          label: 'Edit',
                                          dim: !canEdit,
                                          onTap: canEdit ? _openEdit : () {},
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: _ActionButton(
                                          icon: PhosphorIconsRegular.tag,
                                          label: 'IPTC',
                                          dim: !hasCurrent,
                                          onTap: hasCurrent
                                              ? () => _openIptc()
                                              : () {},
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: _ActionButton(
                                          icon: PhosphorIconsRegular.chatText,
                                          label: 'Caption',
                                          dim: !hasCurrent,
                                          onTap: hasCurrent
                                              ? () => _returnToCaption()
                                              : () {},
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                ],
                                Row(
                                  children: [
                                    Expanded(
                                      child: _ActionButton(
                                        icon: PhosphorIconsRegular.export,
                                        label: picking
                                            ? 'Share $selectedCount'
                                            : 'Share',
                                        dim: dimActions,
                                        onTap: () => _onAction(
                                          action: _ConfirmAction.share,
                                          buttonContext: buttonContext,
                                          visible: filtered,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: _ActionButton(
                                        icon: PhosphorIconsRegular.trash,
                                        label: picking
                                            ? 'Delete $selectedCount'
                                            : 'Delete',
                                        dim: dimActions,
                                        dangerIcon: _selecting && picking,
                                        onTap: () => _onAction(
                                          action: _ConfirmAction.delete,
                                          buttonContext: buttonContext,
                                          visible: filtered,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: _ActionButton(
                                        icon:
                                            PhosphorIconsRegular.uploadSimple,
                                        label: picking
                                            ? 'FTP $selectedCount'
                                            : 'FTP',
                                        dim: dimActions,
                                        ftp: picking,
                                        onTap: () => _onAction(
                                          action: _ConfirmAction.ftp,
                                          buttonContext: buttonContext,
                                          visible: filtered,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_sortMenuOpen)
                Positioned(
                  left: 12,
                  top: MediaQuery.viewPaddingOf(context).top + 40 + 36,
                  child: _SortMenu(
                    sortKey: _sortKey,
                    onPick: (key) {
                      setState(() {
                        _sortKey = key;
                        _sortMenuOpen = false;
                      });
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Compact upload progress that appears beside Select while FTP is running.
class _FtpHeaderProgress extends StatelessWidget {
  const _FtpHeaderProgress({
    required this.progress,
    required this.batchIndex,
    required this.batchTotal,
  });

  final double progress;
  final int batchIndex;
  final int batchTotal;

  @override
  Widget build(BuildContext context) {
    final label = batchTotal > 0
        ? 'Sending $batchIndex/$batchTotal'
        : 'Sending';
    final pct = progress.clamp(0.0, 1.0);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 132),
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: MobileDesign.panel,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: MobileDesign.accentEdge, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              PhosphorIconsBold.arrowUp,
              size: 11,
              color: MobileDesign.accentBright,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileDesign.textStyle(
                      size: 10,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(1),
                    child: SizedBox(
                      height: 2,
                      child: LinearProgressIndicator(
                        value: pct > 0 ? pct : null,
                        backgroundColor: MobileDesign.input,
                        color: MobileDesign.accentBright,
                        minHeight: 2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TextChromeButton extends StatelessWidget {
  const _TextChromeButton({
    required this.label,
    required this.onTap,
    this.on = false,
    this.large = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool on;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final h = large ? 36.0 : 30.0;
    final padH = large ? 12.0 : 10.0;
    final size = large ? 16.0 : 13.0;
    return Material(
      color: on ? MobileDesign.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: h,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: padH),
            child: Center(
              child: Text(
                label,
                style: MobileDesign.textStyle(
                  size: size,
                  weight: FontWeight.w600,
                  color: on ? MobileDesign.text : MobileDesign.accentBright,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SortControl extends StatelessWidget {
  const _SortControl({
    required this.sortKey,
    required this.sortAsc,
    required this.menuOpen,
    required this.onToggleMenu,
    required this.onToggleDir,
  });

  final _SortKey sortKey;
  final bool sortAsc;
  final bool menuOpen;
  final VoidCallback onToggleMenu;
  final VoidCallback onToggleDir;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: MobileDesign.panel,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onToggleMenu,
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(9),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 10, right: 8),
              child: Row(
                children: [
                  Text(
                    sortKey == _SortKey.time ? 'Time' : 'Filename',
                    style: MobileDesign.textStyle(
                      size: 12,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    menuOpen
                        ? PhosphorIconsRegular.caretUp
                        : PhosphorIconsRegular.caretDown,
                    size: 11,
                    color: MobileDesign.textMuted,
                  ),
                ],
              ),
            ),
          ),
          Container(width: 1, height: 34, color: MobileDesign.line),
          SizedBox(
            width: 30,
            height: 34,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: 'Reverse',
              onPressed: onToggleDir,
              icon: Icon(
                sortAsc
                    ? PhosphorIconsBold.arrowUp
                    : PhosphorIconsBold.arrowDown,
                size: 13,
                color: MobileDesign.accentBright,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.sortKey, required this.onPick});

  final _SortKey sortKey;
  final ValueChanged<_SortKey> onPick;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MobileDesign.chip,
      borderRadius: BorderRadius.circular(12),
      elevation: 12,
      shadowColor: Colors.black54,
      child: Container(
        width: 180,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: MobileDesign.line2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
              child: Text(
                'SORT BY',
                style: MobileDesign.textStyle(
                  size: 11,
                  weight: FontWeight.w600,
                  color: MobileDesign.textMuted,
                  letterSpacing: 0.12 * 11,
                ),
              ),
            ),
            _SortMenuRow(
              label: 'Time',
              checked: sortKey == _SortKey.time,
              onTap: () => onPick(_SortKey.time),
            ),
            _SortMenuRow(
              label: 'Filename',
              checked: sortKey == _SortKey.filename,
              onTap: () => onPick(_SortKey.filename),
            ),
          ],
        ),
      ),
    );
  }
}

class _SortMenuRow extends StatelessWidget {
  const _SortMenuRow({
    required this.label,
    required this.checked,
    required this.onTap,
  });

  final String label;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 38,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              SizedBox(
                width: 14,
                child: checked
                    ? const Icon(
                        PhosphorIconsRegular.check,
                        size: 13,
                        color: MobileDesign.accentBright,
                      )
                    : null,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: MobileDesign.textStyle(
                  size: 13,
                  weight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewChip extends StatelessWidget {
  const _ViewChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? MobileDesign.accentSoft : MobileDesign.panel,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 34,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: selected
                ? Border.all(color: MobileDesign.accent, width: 1)
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MobileDesign.textStyle(
                    size: 12,
                    weight: FontWeight.w600,
                    color: selected
                        ? MobileDesign.text
                        : MobileDesign.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: MobileDesign.textStyle(
                  size: 11,
                  weight: FontWeight.w600,
                  color: selected
                      ? MobileDesign.textSecondary
                      : MobileDesign.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.view});

  final _PhotoView view;

  @override
  Widget build(BuildContext context) {
    final sentEmpty = view == _PhotoView.sent;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!sentEmpty)
            const Icon(
              PhosphorIconsBold.checkCircle,
              size: 24,
              color: MobileDesign.ok,
            ),
          if (!sentEmpty) const SizedBox(height: 8),
          Text(
            sentEmpty ? 'Nothing sent yet' : 'Everything is sent',
            style: MobileDesign.textStyle(
              size: 13,
              color: MobileDesign.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _SlideMountTile extends StatelessWidget {
  const _SlideMountTile({
    required this.path,
    required this.cols,
    required this.cacheWidth,
    required this.version,
    required this.selecting,
    required this.selected,
    required this.current,
    required this.captioned,
    this.onFile = false,
    required this.fromCard,
    required this.sent,
    required this.uploadProgress,
    required this.onTap,
    required this.onLongPress,
  });

  final String path;
  final int cols;
  final int cacheWidth;
  final int version;
  final bool selecting;
  final bool selected;
  final bool current;
  final bool captioned;
  final bool onFile;
  final bool fromCard;
  final bool sent;
  final double? uploadProgress;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final uploading = uploadProgress != null;
    final exists = File(path).existsSync();
    final base = p.basenameWithoutExtension(path);
    final digits = RegExp(r'(\d+)(?!.*\d)').firstMatch(base)?.group(1) ?? base;
    final shortName = digits.length <= 6 ? digits : digits.substring(digits.length - 6);
    final filename = cols <= 2 ? base : shortName;

    Color mountBg = MobileDesign.input;
    Color border = const Color(0x1AE8EEF4); // .10
    String? statusWord;
    Color? statusColor;

    if (sent) {
      statusWord = 'SENT';
      statusColor = MobileDesign.ok;
    } else if (captioned) {
      statusWord = 'CAPTIONED';
      statusColor = MobileDesign.captionedWord;
    } else if (onFile) {
      statusWord = 'ON FILE';
      statusColor = const Color(0xFF959AA0);
      // Plain grey mount — no tint.
      mountBg = MobileDesign.input;
    } else if (fromCard) {
      statusWord = 'NEW';
      statusColor = MobileDesign.newWord;
    }

    Widget tile = Material(
      color: mountBg,
      borderRadius: BorderRadius.circular(6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: border, width: 1.5),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 2,
                offset: Offset(0, 1),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Column(
            children: [
              SizedBox(
                height: 17,
                child: Row(
                  children: [
                    Expanded(
                      child: statusWord == null
                          ? const SizedBox.shrink()
                          : Text(
                              statusWord,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MobileDesign.textStyle(
                                size: 9,
                                weight: FontWeight.w700,
                                color: statusColor!,
                                letterSpacing: 0.06 * 9,
                              ),
                            ),
                    ),
                    if (uploading)
                      _UploadTag(
                        progress: uploadProgress!,
                        showPercent: cols <= 3,
                      )
                    else if (sent)
                      const Icon(
                        PhosphorIconsBold.check,
                        size: 11,
                        color: MobileDesign.ok,
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: ColoredBox(
                    color: MobileDesign.windowBg,
                    child: exists
                        ? OrientedFilePreview(
                            path: path,
                            version: version,
                            fit: BoxFit.contain,
                            cacheWidth: cacheWidth,
                          )
                        : const SizedBox.expand(),
                  ),
                ),
              ),
              SizedBox(
                height: 17,
                child: Center(
                  child: Text(
                    filename,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileDesign.textStyle(
                      size: 9,
                      weight: FontWeight.w600,
                      color: MobileDesign.textMuted,
                      letterSpacing: 0.02 * 9,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (selecting) {
      tile = Stack(
        children: [
          tile,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: selected
                      ? const Color(0x2E4A7A96) // .18
                      : Colors.transparent,
                  border: selected
                      ? Border.all(color: MobileDesign.accent, width: 2)
                      : null,
                ),
              ),
            ),
          ),
          Positioned(
            left: 5,
            top: 5,
            child: IgnorePointer(
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? MobileDesign.accent
                      : const Color(0x59001018),
                  border: selected
                      ? null
                      : Border.all(
                          color: const Color(0xD9E8EEF4),
                          width: 1.5,
                        ),
                ),
                child: selected
                    ? const Icon(
                        PhosphorIconsBold.check,
                        size: 12,
                        color: Colors.white,
                      )
                    : null,
              ),
            ),
          ),
        ],
      );
    }

    if (current) {
      tile = Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: MobileDesign.text, width: 2),
        ),
        padding: const EdgeInsets.all(2),
        child: tile,
      );
    }

    return tile;
  }
}

class _UploadTag extends StatelessWidget {
  const _UploadTag({required this.progress, required this.showPercent});

  final double progress;
  final bool showPercent;

  @override
  Widget build(BuildContext context) {
    final pct = (progress.clamp(0.0, 1.0) * 100).round();
    return SizedBox(
      height: 13,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: const Color(0xE0101418),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: MobileDesign.accentEdge, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  PhosphorIconsBold.arrowUp,
                  size: 9,
                  color: MobileDesign.accentBright,
                ),
                if (showPercent) ...[
                  const SizedBox(width: 3),
                  Text(
                    '$pct%',
                    style: MobileDesign.textStyle(
                      size: 9,
                      weight: FontWeight.w700,
                      letterSpacing: 0.04 * 9,
                    ),
                  ),
                ],
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: progress.clamp(0.0, 1.0),
                child: Container(height: 2, color: MobileDesign.accentBright),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.dim = false,
    this.ftp = false,
    this.dangerIcon = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool dim;
  final bool ftp;
  final bool dangerIcon;

  @override
  Widget build(BuildContext context) {
    final fg = dim ? MobileDesign.textMuted : MobileDesign.text;
    final iconColor = dim
        ? MobileDesign.textMuted
        : ftp
            ? MobileDesign.accentBright
            : dangerIcon
                ? MobileDesign.danger
                : MobileDesign.textMuted;
    return Material(
      color: ftp && !dim ? MobileDesign.accentSoft : MobileDesign.chip,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: ftp && !dim
                ? Border.all(color: MobileDesign.accentEdge, width: 1)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: iconColor),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileDesign.textStyle(
                  size: 11,
                  weight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FtpCaptionWarning extends StatelessWidget {
  const _FtpCaptionWarning({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final verb = count == 1 ? 'has' : 'have';
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0x14E8C547),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0x47E8C547)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              PhosphorIconsFill.warning,
              size: 14,
              color: MobileDesign.gold,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '$count $verb no caption yet and will go out with the template only.',
              style: MobileDesign.textStyle(
                size: 13,
                height: 18 / 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.title,
    required this.message,
    required this.confirmLabel,
    this.warning,
    this.confirmGradient,
    this.confirmBg,
    this.confirmFg,
    this.confirmBorder,
    this.danger = false,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final Widget? warning;
  final List<Color>? confirmGradient;
  final Color? confirmBg;
  final Color? confirmFg;
  final Color? confirmBorder;
  final bool danger;

  @override
  Widget build(BuildContext context) {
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
                    title,
                    textAlign: TextAlign.center,
                    style: MobileDesign.textStyle(
                      size: 16,
                      weight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: MobileDesign.textStyle(
                      size: 13,
                      height: 18 / 13,
                      color: MobileDesign.textSecondary,
                    ),
                  ),
                  if (warning != null) warning!,
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: () => Navigator.of(context).pop(true),
                  borderRadius: BorderRadius.circular(14),
                  child: Ink(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: confirmBg,
                      gradient: confirmGradient == null
                          ? null
                          : LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: confirmGradient!,
                              stops: const [0, 0.6, 1],
                            ),
                      border: confirmBorder == null
                          ? null
                          : Border.all(color: confirmBorder!),
                      boxShadow: danger || confirmGradient == null
                          ? null
                          : const [
                              BoxShadow(
                                color: Color(0x404A7A96),
                                blurRadius: 18,
                              ),
                            ],
                    ),
                    child: Center(
                      child: Text(
                        confirmLabel,
                        style: MobileDesign.textStyle(
                          size: 16,
                          weight: FontWeight.w600,
                          color: confirmFg ?? MobileDesign.text,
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
                  onTap: () => Navigator.of(context).pop(false),
                  borderRadius: BorderRadius.circular(14),
                  child: Center(
                    child: Text(
                      'Cancel',
                      style: MobileDesign.textStyle(
                        size: 16,
                        weight: FontWeight.w600,
                        color: MobileDesign.textSecondary,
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
  }
}
