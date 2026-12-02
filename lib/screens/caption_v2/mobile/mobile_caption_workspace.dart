import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../photo_edit/photo_edit_session.dart';
import '../../../services/admin_service.dart';
import '../../../services/mlb_api_service.dart';
import '../../../services/share_session_photos.dart';
import '../../../utils/oriented_image_bytes.dart';
import '../../../widgets/app_styled_dialogs.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_history.dart';
import '../data/caption_v2_controller.dart';
import '../data/effective_verb_catalog.dart';
import '../widgets/frame_status_dot.dart';
import '../widgets/roster_coach_footer.dart';
import '../../../theme/ff_tokens.dart';
import 'mobile_design.dart';
import 'mobile_phone_frame.dart';
import 'mobile_photos.dart';

/// Phone caption screen — layout from `Mobile Caption Viewer.html`.
class MobileCaptionWorkspace extends StatelessWidget {
  const MobileCaptionWorkspace({
    super.key,
    required this.controller,
    required this.editSession,
    required this.pageController,
    required this.onPageChanged,
    required this.onSettings,
    required this.onEditPhoto,
    required this.onViewIptc,
    required this.onOpenPhoto,
    required this.onSavePrevious,
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.onSaveNext,
    required this.onFtp,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
    this.onEditRosters,
    this.onOpenPhotos,
    this.onNewSession,
    this.onGameInfo,
    this.ftpLabel = 'FTP',
    this.showFtp = true,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final PageController pageController;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onSettings;
  final VoidCallback onEditPhoto;
  final VoidCallback onViewIptc;
  final VoidCallback onOpenPhoto;
  final VoidCallback onSavePrevious;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final VoidCallback onSaveNext;
  final VoidCallback? onFtp;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;
  final VoidCallback? onEditRosters;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;
  final String ftpLabel;
  final bool showFtp;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([controller, editSession]),
      builder: (context, _) {
        return ColoredBox(
          color: MobileDesign.bg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MobileCaptionHeader(
                controller: controller,
                onSettings: onSettings,
                onOpenPhotos: onOpenPhotos,
                onNewSession: onNewSession,
                onGameInfo: onGameInfo,
              ),
              MobilePhotoCaptionSection(
                controller: controller,
                editSession: editSession,
                onOpen: () => _MobileFullscreenViewer.open(
                  context,
                  controller: controller,
                  editSession: editSession,
                ),
                onEdit: onEditPhoto,
                onViewIptc: onViewIptc,
              ),
              MobilePeriodRow(controller: controller),
              Expanded(
                child: MobileSwipeBody(
                  controller: controller,
                  pageController: pageController,
                  onPageChanged: onPageChanged,
                  onEditRosters: onEditRosters,
                ),
              ),
              MobileDockBar(
                onSavePrevious: onSavePrevious,
                onCopy: onCopy,
                onPaste: onPaste,
                onPasteLast: onPasteLast,
                captionHistory: captionHistory,
                onCaptionHistorySelect: onCaptionHistorySelect,
                onSaveNext: onSaveNext,
                onFtp: showFtp ? onFtp : null,
                ftpLabel: ftpLabel,
              ),
            ],
          ),
        );
      },
    );
  }
}

class MobileCaptionHeader extends StatelessWidget {
  const MobileCaptionHeader({
    super.key,
    required this.controller,
    required this.onSettings,
    this.onOpenPhotos,
    this.onNewSession,
    this.onGameInfo,
  });

  final CaptionV2Controller controller;
  final VoidCallback onSettings;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;

  @override
  Widget build(BuildContext context) {
    final date = controller.currentGameInfoForCaption().gameDate;
    final wire = _wireLabel(controller);
    final away = controller.awayAbbr.trim().toUpperCase();
    final home = controller.homeAbbr.trim().toUpperCase();
    final matchup = (away.isNotEmpty && home.isNotEmpty)
        ? '$away @ $home'
        : (home.isNotEmpty
            ? home
            : (away.isNotEmpty ? away : 'Caption'));
    final meta = [
      if (date != null) _shortDate(date),
      if (wire.isNotEmpty) wire,
    ].join(' · ');
    final total = controller.imagePaths.length;
    final current = total == 0 ? 0 : controller.currentIndex + 1;

    return MobileSafeHeader(
      height: MobileDesign.headerH,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 8),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: matchup,
                      style: MobileDesign.textStyle(
                        size: 12,
                        weight: FontWeight.w600,
                        color: MobileDesign.text,
                      ),
                    ),
                    if (meta.isNotEmpty)
                      TextSpan(
                        text: ' · $meta',
                        style: MobileDesign.textStyle(
                          size: 12,
                          weight: FontWeight.w500,
                          color: MobileDesign.textSecondary,
                        ),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            Material(
              color: MobileDesign.chip,
              borderRadius: BorderRadius.circular(6),
              child: InkWell(
                onTap: onOpenPhotos ??
                    () => MobilePhotosPage.open(
                          context,
                          controller: controller,
                        ),
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  height: 22,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Center(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '$current',
                              style: MobileDesign.textStyle(
                                size: 11,
                                weight: FontWeight.w600,
                                color: MobileDesign.text,
                              ),
                            ),
                            TextSpan(
                              text: ' / $total',
                              style: MobileDesign.textStyle(
                                size: 11,
                                weight: FontWeight.w600,
                                color: MobileDesign.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (shareSessionPhotosSupported) ...[
              const SizedBox(width: 2),
              Builder(
                builder: (buttonContext) {
                  return IconButton(
                    tooltip: 'Share',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    onPressed: () async {
                      final paths = controller.orderedSelectedImagePaths.isNotEmpty
                          ? controller.orderedSelectedImagePaths
                          : [
                              if (controller.currentPath != null)
                                controller.currentPath!,
                            ];
                      final ok =
                          await shareSessionPhotos(buttonContext, paths);
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Nothing to share'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                    icon: const Icon(
                      PhosphorIconsRegular.export,
                      size: 16,
                      color: MobileDesign.link,
                    ),
                  );
                },
              ),
            ],
            _GearMenu(
              onSettings: onSettings,
              onNewSession: onNewSession,
              onGameInfo: onGameInfo,
            ),
          ],
        ),
      ),
    );
  }
}

class _GearMenu extends StatelessWidget {
  const _GearMenu({
    required this.onSettings,
    this.onNewSession,
    this.onGameInfo,
  });

  final VoidCallback onSettings;
  final VoidCallback? onNewSession;
  final VoidCallback? onGameInfo;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Menu',
      padding: EdgeInsets.zero,
      offset: const Offset(0, 30),
      color: MobileDesign.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: const BorderSide(color: MobileDesign.line2),
      ),
      onSelected: (value) async {
        if (value == 'new') {
          if (onNewSession == null) return;
          final ok = await showAppConfirmDialog(
            context: context,
            title: 'New session',
            message: 'Leave this caption session and start a new one?',
            cancelLabel: 'Cancel',
            confirmLabel: 'New session',
          );
          if (ok == true) onNewSession!();
          return;
        }
        if (value == 'game') {
          onGameInfo?.call();
          return;
        }
        if (value == 'admin') {
          onSettings();
        }
      },
      itemBuilder: (context) => [
        if (onNewSession != null)
          PopupMenuItem<String>(
            value: 'new',
            child: Text(
              'New session',
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w500,
              ),
            ),
          ),
        if (onGameInfo != null)
          PopupMenuItem<String>(
            value: 'game',
            child: Text(
              'Game info',
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w500,
              ),
            ),
          ),
        PopupMenuItem<String>(
          value: 'admin',
          child: Text(
            AdminService.isActuallyAdminSync() ? 'Admin' : 'Settings',
            style: MobileDesign.textStyle(
              size: 14,
              weight: FontWeight.w500,
            ),
          ),
        ),
      ],
      child: const SizedBox(
        width: 30,
        height: 30,
        child: Center(
          child: Icon(
            PhosphorIconsRegular.gearSix,
            size: 16,
            color: MobileDesign.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// Photo on top (full frame, no crop) + meta + caption underneath.
class MobilePhotoCaptionSection extends StatefulWidget {
  const MobilePhotoCaptionSection({
    super.key,
    required this.controller,
    required this.editSession,
    required this.onOpen,
    required this.onEdit,
    required this.onViewIptc,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onViewIptc;

  @override
  State<MobilePhotoCaptionSection> createState() =>
      _MobilePhotoCaptionSectionState();
}

class _MobilePhotoCaptionSectionState extends State<MobilePhotoCaptionSection> {
  static final Map<String, double> _aspectCache = {};
  double? _aspect;
  String? _loadingPath;

  CaptionV2Controller get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _resolveAspect();
  }

  @override
  void didUpdateWidget(covariant MobilePhotoCaptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller.currentPath != c.currentPath ||
        oldWidget.controller.currentIndex != c.currentIndex) {
      _resolveAspect();
    }
  }

  void _resolveAspect() {
    final path = c.currentPath;
    if (path == null) {
      setState(() {
        _aspect = null;
        _loadingPath = null;
      });
      return;
    }
    final cached = _aspectCache[path];
    if (cached != null) {
      setState(() {
        _aspect = cached;
        _loadingPath = path;
      });
      return;
    }
    _loadingPath = path;
    unawaited(_loadAspect(path));
  }

  Future<void> _loadAspect(String path) async {
    try {
      final bytes = await OrientedImageBytes.load(path, maxWidth: 96);
      if (bytes == null || bytes.isEmpty) return;
      final decoded = img.decodeImage(bytes);
      if (decoded == null || decoded.height <= 0) return;
      final aspect = decoded.width / decoded.height;
      _aspectCache[path] = aspect;
      if (!mounted || _loadingPath != path) return;
      setState(() => _aspect = aspect);
    } catch (_) {
      // Keep last known / null; layout falls back to landscape-ish.
    }
  }

  String _captureTimeLabel() {
    final path = c.currentPath;
    if (path == null) return '';
    final value = c.captureByPath[path];
    if (value == null) return '';
    return _twelveHourTime(value);
  }

  bool get _isSaved {
    final state = c.currentFrameState;
    return state == FrameState.saved || state == FrameState.sent;
  }

  @override
  Widget build(BuildContext context) {
    final aspect = (_aspect ?? 1.5).clamp(0.35, 3.0);
    final fileName = c.currentFileName;
    final timeLabel = _captureTimeLabel();
    final saved = _isSaved;

    return LayoutBuilder(
      builder: (context, constraints) {
        final screenH = MediaQuery.sizeOf(context).height;
        // Full width on top; height follows aspect so the whole frame fits.
        // Keep the band compact so roster/actions stay usable.
        final w = constraints.maxWidth;
        final naturalH = w / aspect;
        final maxH = screenH * 0.24;
        final h = naturalH.clamp(100.0, maxH);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PhotoFrame(
              controller: c,
              editSession: widget.editSession,
              width: w,
              height: h,
              radius: 0,
              saved: saved,
              onOpen: widget.onOpen,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      fileName,
                      overflow: TextOverflow.ellipsis,
                      style: MobileDesign.textStyle(
                        size: 11,
                        weight: FontWeight.w500,
                        color: MobileDesign.textMuted,
                      ),
                    ),
                  ),
                  if (timeLabel.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    const Icon(
                      PhosphorIconsRegular.clock,
                      size: 11,
                      color: MobileDesign.textMuted,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      timeLabel,
                      style: MobileDesign.textStyle(
                        size: 11,
                        weight: FontWeight.w500,
                        color: MobileDesign.textMuted,
                      ),
                    ),
                  ],
                  const Spacer(),
                  _IptcEditRow(
                    onViewIptc: widget.onViewIptc,
                    onEdit: widget.onEdit,
                    equalWidth: false,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: MobileCaptionContent(controller: c),
            ),
          ],
        );
      },
    );
  }
}

class _PhotoFrame extends StatelessWidget {
  const _PhotoFrame({
    required this.controller,
    required this.editSession,
    required this.width,
    required this.height,
    required this.radius,
    required this.saved,
    required this.onOpen,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;
  final double width;
  final double height;
  final double radius;
  final bool saved;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final paths = controller.imagePaths;
    final path = paths.isEmpty
        ? null
        : paths[controller.currentIndex.clamp(0, paths.length - 1)];
    final grade = editSession.adjustmentsFor(path);
    final cropping = editSession.cropping;
    final viewCrop =
        path == null || cropping ? null : editSession.cropFor(path);

    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: ColoredBox(
          color: MobileDesign.photoChrome,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                onTap: cropping ? null : onOpen,
                child: path == null
                    ? const Center(
                        child: Icon(
                          PhosphorIconsRegular.image,
                          size: 36,
                          color: MobileDesign.textMuted,
                        ),
                      )
                    : OrientedFilePreview(
                        key: ValueKey(
                          'mobile-band-$path-${controller.imageContentStamp(path)}',
                        ),
                        path: path,
                        version: controller.imageContentStamp(path),
                        fit: BoxFit.contain,
                        cacheWidth: OrientedImageBytes.mobilePreviewMaxWidth,
                        adjustments: grade.isNeutral ? null : grade,
                        viewCrop: viewCrop != null && !viewCrop.isFull
                            ? viewCrop
                            : null,
                        quarterTurns: editSession.rotationFor(path),
                      ),
              ),
              if (saved)
                const Positioned(
                  left: 6,
                  top: 6,
                  child: _SavedBadge(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SavedBadge extends StatelessWidget {
  const _SavedBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: const Color(0xD1101418),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            PhosphorIconsBold.check,
            size: 12,
            color: MobileDesign.ok,
          ),
          const SizedBox(width: 4),
          Text(
            'Saved',
            style: MobileDesign.textStyle(
              size: 11,
              weight: FontWeight.w600,
              color: MobileDesign.ok,
            ),
          ),
        ],
      ),
    );
  }
}

class _IptcEditRow extends StatelessWidget {
  const _IptcEditRow({
    required this.onViewIptc,
    required this.onEdit,
    required this.equalWidth,
  });

  final VoidCallback onViewIptc;
  final VoidCallback onEdit;
  final bool equalWidth;

  @override
  Widget build(BuildContext context) {
    final iptc = _ChromeButton(
      icon: PhosphorIconsRegular.tag,
      label: 'IPTC',
      onTap: onViewIptc,
    );
    final edit = _ChromeButton(
      icon: PhosphorIconsRegular.crop,
      label: 'Edit',
      onTap: onEdit,
    );
    if (equalWidth) {
      return Row(
        children: [
          Expanded(child: iptc),
          const SizedBox(width: 4),
          Expanded(child: edit),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        iptc,
        const SizedBox(width: 4),
        edit,
      ],
    );
  }
}

class _ChromeButton extends StatelessWidget {
  const _ChromeButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MobileDesign.chip,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: MobileDesign.line),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: MobileDesign.textSecondary),
              const SizedBox(width: 4),
              Text(
                label,
                style: MobileDesign.textStyle(
                  size: 11,
                  weight: FontWeight.w600,
                  color: MobileDesign.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MobileCaptionContent extends StatelessWidget {
  const MobileCaptionContent({super.key, required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final personality = _personalityLabel(controller);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 26,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              personality.isEmpty ? '—' : personality,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MobileDesign.textStyle(
                size: 12,
                weight: FontWeight.w600,
                color: MobileDesign.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        _MobileCaptionText(controller: controller),
      ],
    );
  }
}

class _MobileCaptionText extends StatelessWidget {
  const _MobileCaptionText({required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final caption = controller.displayedCaption.trim();
    final idle = caption.isEmpty;
    if (idle) {
      return Text(
        'Tap a player to start the caption.',
        style: MobileDesign.textStyle(
          size: 12,
          height: 16 / 12,
          color: MobileDesign.textMuted,
        ),
      );
    }
    return Text.rich(
      _buildCaptionSpan(controller, caption),
      style: MobileDesign.textStyle(
        size: 12,
        height: 16 / 12,
        color: MobileDesign.text,
      ),
    );
  }
}

TextSpan _buildCaptionSpan(CaptionV2Controller c, String full) {
  final templateStyle = MobileDesign.textStyle(
    size: 12,
    height: 16 / 12,
    weight: FontWeight.w500,
    color: MobileDesign.textSecondary,
  );
  final bodyStyle = MobileDesign.textStyle(
    size: 12,
    height: 16 / 12,
    weight: FontWeight.w500,
    color: MobileDesign.text,
  );
  final playerStyle = bodyStyle.copyWith(fontWeight: FontWeight.w600);
  final verbStyle = bodyStyle.copyWith(color: MobileDesign.warm);

  final body = c.buildCaptionBody().trim();
  final verb = c.verbChipLabel.trim();
  final player = (c.selectedPlayer?.fullName ?? '').trim();

  if (body.isEmpty) {
    return TextSpan(text: full, style: templateStyle);
  }

  final idx = full.indexOf(body);
  if (idx < 0) {
    return TextSpan(text: full, style: bodyStyle);
  }

  final children = <InlineSpan>[];
  if (idx > 0) {
    children.add(TextSpan(text: full.substring(0, idx), style: templateStyle));
  }
  children.addAll(_annotateBody(body, player, verb, bodyStyle, playerStyle, verbStyle));
  final end = idx + body.length;
  if (end < full.length) {
    children.add(TextSpan(text: full.substring(end), style: templateStyle));
  }
  return TextSpan(children: children);
}

List<InlineSpan> _annotateBody(
  String body,
  String player,
  String verb,
  TextStyle bodyStyle,
  TextStyle playerStyle,
  TextStyle verbStyle,
) {
  final marks = <({int start, int end, bool verb, bool player})>[];
  void addMark(String phrase, {required bool isVerb, required bool isPlayer}) {
    if (phrase.isEmpty) return;
    var from = 0;
    while (from < body.length) {
      final i = body.toLowerCase().indexOf(phrase.toLowerCase(), from);
      if (i < 0) break;
      marks.add((
        start: i,
        end: i + phrase.length,
        verb: isVerb,
        player: isPlayer,
      ));
      from = i + phrase.length;
    }
  }

  addMark(verb, isVerb: true, isPlayer: false);
  addMark(player, isVerb: false, isPlayer: true);
  if (marks.isEmpty) {
    return [TextSpan(text: body, style: bodyStyle)];
  }
  marks.sort((a, b) => a.start.compareTo(b.start));

  final out = <InlineSpan>[];
  var cursor = 0;
  for (final m in marks) {
    if (m.start < cursor) continue;
    if (m.start > cursor) {
      out.add(TextSpan(text: body.substring(cursor, m.start), style: bodyStyle));
    }
    final style = m.verb
        ? verbStyle
        : (m.player ? playerStyle : bodyStyle);
    out.add(TextSpan(text: body.substring(m.start, m.end), style: style));
    cursor = m.end;
  }
  if (cursor < body.length) {
    out.add(TextSpan(text: body.substring(cursor), style: bodyStyle));
  }
  return out;
}

String _personalityLabel(CaptionV2Controller c) {
  // Controller field is source of truth (embedded IPTC after load, or roster
  // names once the user has real frame picks). Pin-only must not hide file
  // Personality. Getty form: Name;Name — no spaces around the semicolon.
  final live = c.personality.trim();
  if (live.isNotEmpty) return live.replaceAll(RegExp(r'\s*;\s*'), ';');
  final embedded = c.originalPersonality.trim();
  if (embedded.isNotEmpty) {
    return embedded.replaceAll(RegExp(r'\s*;\s*'), ';');
  }
  if (c.selectedPlayers.isNotEmpty) {
    final names = <String>[
      for (final row in c.selectedPlayers)
        if (row.player.fullName.trim().isNotEmpty) row.player.fullName.trim(),
    ];
    if (names.isNotEmpty) return names.join(';');
  }
  return '';
}

class MobilePeriodRow extends StatelessWidget {
  const MobilePeriodRow({super.key, required this.controller});

  final CaptionV2Controller controller;

  @override
  Widget build(BuildContext context) {
    final reg = controller.timingRegulationCount;
    final otLabel = controller.sport.toLowerCase() == 'soccer'
        ? 'ET'
        : (controller.sport.toLowerCase() == 'baseball' ? 'X' : 'OT');
    final chips = <_PeriodChip>[
      _PeriodChip(
        label: 'Pre',
        selected: controller.preGame,
        onTap: () => controller.setPre(!controller.preGame),
      ),
      for (var i = 1; i <= reg; i++)
        _PeriodChip(
          label: '$i',
          selected: !controller.preGame &&
              !controller.postGame &&
              controller.inning == i,
          onTap: () {
            controller.activateInning();
            controller.setInning(i);
          },
        ),
      _PeriodChip(
        label: otLabel,
        selected: !controller.preGame &&
            !controller.postGame &&
            controller.inning > reg,
        onTap: () {
          controller.activateInning();
          controller.setInning(reg + 1);
        },
      ),
      _PeriodChip(
        label: 'Post',
        selected: controller.postGame,
        onTap: () => controller.setPost(!controller.postGame),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              'PERIOD',
              style: MobileDesign.textStyle(
                size: 10,
                weight: FontWeight.w600,
                letterSpacing: 0.12 * 10,
                color: MobileDesign.textMuted,
              ),
            ),
          ),
          for (final chip in chips)
            Expanded(
              child: _PeriodChipButton(chip: chip),
            ),
        ],
      ),
    );
  }
}

class _PeriodChip {
  const _PeriodChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
}

class _PeriodChipButton extends StatelessWidget {
  const _PeriodChipButton({required this.chip});
  final _PeriodChip chip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Material(
        color: chip.selected ? MobileDesign.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: chip.onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 32,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: chip.selected
                  ? Border.all(color: MobileDesign.line2)
                  : null,
            ),
            alignment: Alignment.center,
            child: Text(
              chip.label,
              style: MobileDesign.textStyle(
                size: 13,
                weight: FontWeight.w600,
                color: chip.selected
                    ? MobileDesign.text
                    : MobileDesign.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MobileSwipeBody extends StatefulWidget {
  const MobileSwipeBody({
    super.key,
    required this.controller,
    required this.pageController,
    required this.onPageChanged,
    this.onEditRosters,
  });

  final CaptionV2Controller controller;
  final PageController pageController;
  final ValueChanged<int> onPageChanged;
  final VoidCallback? onEditRosters;

  @override
  State<MobileSwipeBody> createState() => _MobileSwipeBodyState();
}

class _MobileSwipeBodyState extends State<MobileSwipeBody> {
  double _tabProgress = 0;
  int _scrollLock = -1;

  CaptionV2Controller get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _tabProgress = c.columnFocus.clamp(0, 2).toDouble();
    widget.pageController.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.pageController.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (!widget.pageController.hasClients || _scrollLock >= 0) return;
    final page = widget.pageController.page ?? _tabProgress;
    if ((page - _tabProgress).abs() > 0.001) {
      setState(() => _tabProgress = page);
    }
  }

  void _go(int i) {
    _scrollLock = i;
    setState(() => _tabProgress = i.toDouble());
    widget.onPageChanged(i);
    widget.pageController
        .animateToPage(
          i,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
      if (mounted) setState(() => _scrollLock = -1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final single = c.singleTeamMode;
    final pageCount = single ? 2 : 3;
    final focus = _tabProgress.round().clamp(0, pageCount - 1);
    final tabs = <String>[
      c.homeAbbr.isEmpty ? 'Home' : c.homeAbbr,
      'Actions',
      if (!single) (c.awayAbbr.isEmpty ? 'Away' : c.awayAbbr),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: MobileDesign.panel,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        Expanded(
                          child: _SegmentTab(
                            label: tabs[i],
                            selected: focus == i,
                            onTap: () => _go(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _TabSettingsButton(
                controller: c,
                focus: focus,
                onEditRosters: widget.onEditRosters,
              ),
            ],
          ),
        ),
        Expanded(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              gestureSettings: DeviceGestureSettings(
                touchSlop:
                    (MediaQuery.maybeGestureSettingsOf(context)?.touchSlop ??
                            kTouchSlop) +
                        8,
              ),
            ),
            child: ScrollConfiguration(
              behavior: const MobileDragScrollBehavior(),
              child: PageView(
                controller: widget.pageController,
                onPageChanged: (i) {
                  if (_scrollLock < 0) {
                    setState(() => _tabProgress = i.toDouble());
                  }
                  widget.onPageChanged(i);
                },
                children: [
                  MobilePlayerPane(
                    controller: c,
                    isHome: true,
                  ),
                  MobileActionsPane(controller: c),
                  if (!single)
                    MobilePlayerPane(
                      controller: c,
                      isHome: false,
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? MobileDesign.chip : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: selected ? Border.all(color: MobileDesign.line2) : null,
          ),
          child: Text(
            label,
            style: MobileDesign.textStyle(
              size: 13,
              weight: FontWeight.w600,
              color: selected ? MobileDesign.text : MobileDesign.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _TabSettingsButton extends StatelessWidget {
  const _TabSettingsButton({
    required this.controller,
    required this.focus,
    this.onEditRosters,
  });

  final CaptionV2Controller controller;
  final int focus;
  final VoidCallback? onEditRosters;

  static const _editValue = 'edit';

  @override
  Widget build(BuildContext context) {
    final isActions = focus == 1;
    return PopupMenuButton<Object>(
      tooltip: 'Tab settings',
      enabled: !isActions,
      padding: EdgeInsets.zero,
      offset: const Offset(0, 40),
      color: MobileDesign.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: MobileDesign.line2),
      ),
      onSelected: (value) {
        if (value is RosterSortMode) {
          controller.setRosterSortField(value);
          return;
        }
        if (value == _editValue) onEditRosters?.call();
      },
      itemBuilder: (context) => [
        for (final mode in RosterSortMode.values)
          PopupMenuItem<Object>(
            value: mode,
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: mode == controller.rosterSort
                      ? const Icon(
                          PhosphorIconsBold.check,
                          size: 14,
                          color: MobileDesign.accent,
                        )
                      : null,
                ),
                Text(
                  switch (mode) {
                    RosterSortMode.number => 'Jersey #',
                    RosterSortMode.firstName => 'First name',
                    RosterSortMode.lastName => 'Last name',
                  },
                  style: MobileDesign.textStyle(
                    size: 14,
                    weight: mode == controller.rosterSort
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        if (onEditRosters != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem<Object>(
            value: _editValue,
            child: Text(
              'Edit roster',
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: MobileDesign.panel,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          PhosphorIconsRegular.slidersHorizontal,
          size: 16,
          color: isActions
              ? MobileDesign.textMuted.withValues(alpha: 0.45)
              : MobileDesign.textSecondary,
        ),
      ),
    );
  }
}

class MobilePlayerPane extends StatelessWidget {
  const MobilePlayerPane({
    super.key,
    required this.controller,
    required this.isHome,
  });

  final CaptionV2Controller controller;
  final bool isHome;

  static String? _jersey(Player player) {
    var raw = player.jerseyNumber?.trim() ?? '';
    while (raw.startsWith('#')) {
      raw = raw.substring(1).trim();
    }
    return raw.isEmpty ? null : raw;
  }

  Widget _chipButton({
    required String top,
    required String bottom,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return _MobileQuickTap(
      onTap: onTap,
      color: selected ? MobileDesign.accentSoft : MobileDesign.chip,
      pressedColor:
          selected ? MobileDesign.accentSoft : MobileDesign.hover,
      borderRadius: BorderRadius.circular(MobileDesign.playerRadius),
      border: selected ? Border.all(color: MobileDesign.accent) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              top.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: MobileDesign.textStyle(
                size: 8.5,
                weight: FontWeight.w600,
                letterSpacing: 0.04 * 8.5,
                color: MobileDesign.textSecondary,
              ),
            ),
            Text(
              bottom,
              maxLines: 1,
              style: MobileDesign.textStyle(
                size: bottom.length > 2 ? 15 : 18,
                weight: FontWeight.w700,
                height: 20 / 18,
                color: MobileDesign.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Hot-reload / mid-session: fetch coaches if roster is up but staff isn't.
    if (controller.sessionReady &&
        ((isHome ? controller.homeRoster : controller.awayRoster).isNotEmpty) &&
        ((isHome ? controller.homeStaff : controller.awayStaff).isEmpty)) {
      unawaited(controller.ensureStaffLoaded());
    }
    final players = isHome ? controller.homeRoster : controller.awayRoster;
    final staff = isHome ? controller.homeStaff : controller.awayStaff;
    if (players.isEmpty && staff.isEmpty) {
      return Center(
        child: Text(
          'No roster',
          style: MobileDesign.textStyle(
            size: 14,
            color: MobileDesign.textSecondary,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Column(
        children: [
          Expanded(
            child: players.isEmpty
                ? const SizedBox.shrink()
                : GridView.builder(
                    padding: EdgeInsets.zero,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 5,
                      mainAxisSpacing: MobileDesign.playerGap,
                      crossAxisSpacing: MobileDesign.playerGap,
                      mainAxisExtent: MobileDesign.playerH,
                    ),
                    itemCount: players.length,
                    itemBuilder: (context, index) {
                      final player = players[index];
                      final selected = controller.isPlayerSelected(
                        player,
                        isHome: isHome,
                      );
                      final jersey = _jersey(player) ?? '—';
                      final last =
                          CaptionV2Controller.playerLastName(player).trim();
                      final short = last.isEmpty
                          ? player.fullName.trim()
                          : last.split(RegExp(r'\s+')).first;
                      return _chipButton(
                        top: short,
                        bottom: jersey,
                        selected: selected,
                        onTap: () {
                          controller.selectPlayer(
                            player,
                            isHome: isHome,
                            advanceTab: false,
                          );
                        },
                      );
                    },
                  ),
          ),
          if (staff.isNotEmpty)
            RosterCoachFooter(
              controller: controller,
              isHome: isHome,
              tokens: Theme.of(context).extension<FfTokens>() ?? FfTokens.dark,
              compactPadding: true,
            ),
        ],
      ),
    );
  }
}

class MobileActionsPane extends StatelessWidget {
  const MobileActionsPane({super.key, required this.controller});

  final CaptionV2Controller controller;

  List<EffectiveVerb> _allVerbs() {
    final out = <EffectiveVerb>[];
    final seen = <String>{};
    for (final cat in controller.verbCategories) {
      for (final v
          in controller.verbDefinitionsByCategory[cat] ??
              const <EffectiveVerb>[]) {
        if (seen.add(v.key)) out.add(v);
      }
    }
    out.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return out;
  }

  void _toggleVerb(EffectiveVerb verb) {
    final selected = controller.selectedVerb;
    if (selected == verb.key) {
      controller.clearSelectedVerb();
    } else {
      controller.selectVerb(verb.key);
    }
  }

  @override
  Widget build(BuildContext context) {
    final verbs = _allVerbs();
    final selected = controller.selectedVerb;
    if (verbs.isEmpty) {
      return Center(
        child: Text(
          'No verbs',
          style: MobileDesign.textStyle(
            size: 14,
            color: MobileDesign.textSecondary,
          ),
        ),
      );
    }
    return _MobileFiveColVerbsPanel(
      verbs: verbs,
      selectedKey: selected,
      onSelect: _toggleVerb,
    );
  }
}

/// Alphabetical fills down column 1, then column 2, … (5 columns).
class _MobileFiveColVerbsPanel extends StatelessWidget {
  const _MobileFiveColVerbsPanel({
    required this.verbs,
    required this.selectedKey,
    required this.onSelect,
  });

  final List<EffectiveVerb> verbs;
  final String? selectedKey;
  final ValueChanged<EffectiveVerb> onSelect;

  Widget _tile(EffectiveVerb verb, double height) {
    final on = selectedKey == verb.key;
    return SizedBox(
      height: height,
      child: _MobileQuickTap(
        onTap: () => onSelect(verb),
        color: on ? MobileDesign.accentSoft : MobileDesign.chip,
        pressedColor: on ? MobileDesign.accentSoft : MobileDesign.hover,
        borderRadius: BorderRadius.circular(MobileDesign.playerRadius),
        border: on ? Border.all(color: MobileDesign.accentEdge) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              verb.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MobileDesign.textStyle(
                size: height < 32 ? 11 : 12,
                weight: on ? FontWeight.w700 : FontWeight.w600,
                height: 1.15,
                color: MobileDesign.text,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const pad = 12.0;
        const gap = 6.0;
        const cols = 5;
        final rows = (verbs.length / cols).ceil().clamp(1, 99);
        final availableH = constraints.maxHeight - pad * 2;
        const idealH = 38.0;
        final fitH = rows <= 1
            ? idealH
            : ((availableH - gap * (rows - 1)) / rows).clamp(28.0, idealH);

        final columns = List.generate(cols, (col) {
          final start = col * rows;
          if (start >= verbs.length) return const <EffectiveVerb>[];
          final end = (start + rows).clamp(0, verbs.length);
          return verbs.sublist(start, end);
        });

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(pad, 4, pad, pad),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < cols; c++) ...[
                if (c > 0) const SizedBox(width: gap),
                Expanded(
                  child: Column(
                    children: [
                      for (var r = 0; r < columns[c].length; r++) ...[
                        if (r > 0) SizedBox(height: gap),
                        _tile(columns[c][r], fitH),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MobileQuickTap extends StatefulWidget {
  const _MobileQuickTap({
    required this.onTap,
    required this.color,
    required this.pressedColor,
    required this.borderRadius,
    required this.child,
    this.border,
    this.bottomBorder = false,
  });

  final VoidCallback onTap;
  final Color color;
  final Color pressedColor;
  final BorderRadius borderRadius;
  final Widget child;
  final BoxBorder? border;
  final bool bottomBorder;

  @override
  State<_MobileQuickTap> createState() => _MobileQuickTapState();
}

class _MobileQuickTapState extends State<_MobileQuickTap> {
  static const _slop = 14.0;

  int? _pointer;
  Offset? _down;
  bool _pressed = false;
  bool _armed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  void _clearPointer() {
    _pointer = null;
    _down = null;
    _armed = false;
    _setPressed(false);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (_pointer != null) return;
        _pointer = event.pointer;
        _down = event.position;
        _armed = true;
        _setPressed(true);
      },
      onPointerMove: (event) {
        if (event.pointer != _pointer || _down == null) return;
        if ((event.position - _down!).distance > _slop) {
          _armed = false;
          _setPressed(false);
        }
      },
      onPointerUp: (event) {
        if (event.pointer != _pointer) return;
        final fire = _armed;
        _clearPointer();
        if (fire) widget.onTap();
      },
      onPointerCancel: (event) {
        if (event.pointer != _pointer) return;
        _clearPointer();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 40),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: _pressed ? widget.pressedColor : widget.color,
          borderRadius: widget.borderRadius,
          border: widget.border ??
              (widget.bottomBorder
                  ? const Border(
                      bottom: BorderSide(color: MobileDesign.line),
                    )
                  : null),
        ),
        child: widget.child,
      ),
    );
  }
}

class MobileDockBar extends StatelessWidget {
  const MobileDockBar({
    super.key,
    required this.onSavePrevious,
    required this.onCopy,
    required this.onPaste,
    required this.onPasteLast,
    required this.onSaveNext,
    this.captionHistory = const [],
    this.onCaptionHistorySelect,
    this.onFtp,
    this.ftpLabel = 'FTP',
  });

  final VoidCallback onSavePrevious;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onPasteLast;
  final VoidCallback onSaveNext;
  final List<CaptionHistoryEntry> captionHistory;
  final ValueChanged<CaptionHistoryEntry>? onCaptionHistorySelect;
  final VoidCallback? onFtp;
  final String ftpLabel;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: MobileDesign.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: MobileDesign.chip,
                  borderRadius:
                      BorderRadius.circular(MobileDesign.dockRadius),
                ),
                child: SizedBox(
                  height: MobileDesign.dockH,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _DockTool(
                        width: 36,
                        tooltip: 'Copy caption',
                        onTap: onCopy,
                        icon: PhosphorIconsRegular.copy,
                      ),
                      _DockTool(
                        width: 36,
                        tooltip: 'Paste caption',
                        onTap: onPaste,
                        icon: PhosphorIconsRegular.clipboardText,
                      ),
                      _DockTool(
                        width: 36,
                        tooltip: 'Paste last caption',
                        onTap: onPasteLast,
                        icon: PhosphorIconsRegular.arrowBendDownLeft,
                      ),
                      Container(
                        width: 1,
                        height: 20,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        color: MobileDesign.line,
                      ),
                      _DockHistoryTool(
                        entries: captionHistory,
                        onSelect: onCaptionHistorySelect,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _DockSaveNav(
                tooltip: 'Save and previous photo',
                onTap: onSavePrevious,
                leading: true,
              ),
              const SizedBox(width: 6),
              _DockPrimary(
                label: 'Save',
                onTap: onSaveNext,
                expand: onFtp == null,
              ),
              if (onFtp != null) ...[
                const SizedBox(width: 6),
                Expanded(
                  child: _DockFtp(
                    label: ftpLabel,
                    onTap: onFtp,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DockTool extends StatelessWidget {
  const _DockTool({
    required this.tooltip,
    required this.onTap,
    required this.icon,
    this.width = 36,
  });

  final String tooltip;
  final VoidCallback? onTap;
  final IconData icon;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
        child: SizedBox(
          width: width,
          height: MobileDesign.dockH,
          child: Center(
            child: Icon(
              icon,
              size: 18,
              color: onTap == null
                  ? MobileDesign.textMuted
                  : MobileDesign.text,
            ),
          ),
        ),
      ),
    );
  }
}

class _DockHistoryTool extends StatelessWidget {
  const _DockHistoryTool({
    required this.entries,
    this.onSelect,
  });

  final List<CaptionHistoryEntry> entries;
  final ValueChanged<CaptionHistoryEntry>? onSelect;

  @override
  Widget build(BuildContext context) {
    final recent = entries.take(5).toList(growable: false);
    final enabled = onSelect != null && recent.isNotEmpty;
    return PopupMenuButton<int>(
      tooltip: 'Caption history',
      enabled: enabled,
      padding: EdgeInsets.zero,
      offset: const Offset(0, -8),
      color: MobileDesign.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: MobileDesign.line2),
      ),
      onSelected: (index) {
        if (index < 0 || index >= recent.length) return;
        onSelect?.call(recent[index]);
      },
      itemBuilder: (context) {
        if (recent.isEmpty) {
          return [
            PopupMenuItem<int>(
              enabled: false,
              value: -1,
              child: Text(
                'No caption history',
                style: MobileDesign.textStyle(
                  size: 13,
                  color: MobileDesign.textSecondary,
                ),
              ),
            ),
          ];
        }
        return [
          for (var i = 0; i < recent.length; i++)
            PopupMenuItem<int>(
              value: i,
              child: SizedBox(
                width: 260,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recent[i].body.trim().isEmpty
                          ? '(empty caption)'
                          : recent[i].body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MobileDesign.textStyle(
                        size: 13,
                        weight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatCaptionHistoryAgo(recent[i].savedAt),
                      style: MobileDesign.textStyle(
                        size: 11,
                        color: MobileDesign.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ];
      },
      child: SizedBox(
        width: 36,
        height: MobileDesign.dockH,
        child: Center(
          child: Icon(
            PhosphorIconsRegular.clockCounterClockwise,
            size: 18,
            color: enabled ? MobileDesign.text : MobileDesign.textMuted,
          ),
        ),
      ),
    );
  }
}

class _DockSaveNav extends StatelessWidget {
  const _DockSaveNav({
    required this.onTap,
    required this.leading,
    this.tooltip,
  });

  final VoidCallback onTap;
  final bool leading;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: MobileDesign.chip,
      borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
        child: SizedBox(
          height: MobileDesign.dockH,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leading) ...[
                  const Icon(
                    PhosphorIconsRegular.caretLeft,
                    size: 14,
                    color: MobileDesign.text,
                  ),
                  const SizedBox(width: 2),
                ],
                Text(
                  'Save',
                  style: MobileDesign.textStyle(
                    size: 13,
                    weight: FontWeight.w700,
                    color: MobileDesign.text,
                  ),
                ),
                if (!leading) ...[
                  const SizedBox(width: 2),
                  const Icon(
                    PhosphorIconsRegular.caretRight,
                    size: 14,
                    color: MobileDesign.text,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

class _DockFtp extends StatelessWidget {
  const _DockFtp({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MobileDesign.chip,
      borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
        child: SizedBox(
          height: MobileDesign.dockH,
          child: Center(
            child: Text(
              label,
              style: MobileDesign.textStyle(
                size: 15,
                weight: FontWeight.w800,
                color: MobileDesign.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockPrimary extends StatelessWidget {
  const _DockPrimary({
    required this.label,
    required this.onTap,
    this.expand = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final body = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF243848),
            Color(0xFF15242E),
            Color(0xFF0E181F),
          ],
          stops: [0.0, 0.6, 1.0],
        ),
        border: Border.all(color: const Color(0xF24A7A96)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x404A7A96),
            blurRadius: 18,
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(MobileDesign.dockRadius),
          child: SizedBox(
            height: MobileDesign.dockH,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: expand ? 0 : 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: MobileDesign.textStyle(
                      size: 14,
                      weight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(
                    PhosphorIconsRegular.caretRight,
                    size: 14,
                    color: Colors.white,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (expand) return Expanded(child: body);
    return body;
  }
}

/// Full-screen black viewer: contain, swipe, pinch, ✕.
class _MobileFullscreenViewer extends StatefulWidget {
  const _MobileFullscreenViewer({
    required this.controller,
    required this.editSession,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession editSession;

  static Future<void> open(
    BuildContext context, {
    required CaptionV2Controller controller,
    required PhotoEditSession editSession,
  }) {
    // Priority-warm current (and neighbors) at fullscreen size so the first
    // enlarge isn't stuck on a cold full-JPEG decode.
    final paths = controller.imagePaths;
    final index = controller.currentIndex;
    if (index >= 0 && index < paths.length) {
      unawaited(
        OrientedImageBytes.load(
          paths[index],
          maxWidth: OrientedImageBytes.mobileFullscreenMaxWidth,
          priority: true,
        ),
      );
    }
    final neighborJobs = <OrientedPrefetchJob>[];
    for (final i in [index + 1, index - 1]) {
      if (i < 0 || i >= paths.length) continue;
      neighborJobs.add(
        OrientedPrefetchJob(
          path: paths[i],
          maxWidth: OrientedImageBytes.mobileFullscreenMaxWidth,
        ),
      );
    }
    if (neighborJobs.isNotEmpty) {
      unawaited(
        OrientedImageBytes.prefetchAll(
          neighborJobs,
          isCurrent: () => true,
        ),
      );
    }

    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        barrierColor: Colors.black,
        pageBuilder: (_, __, ___) => _MobileFullscreenViewer(
          controller: controller,
          editSession: editSession,
        ),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  State<_MobileFullscreenViewer> createState() =>
      _MobileFullscreenViewerState();
}

class _MobileFullscreenViewerState extends State<_MobileFullscreenViewer> {
  late final PageController _pages;
  final Map<int, TransformationController> _transforms = {};

  @override
  void initState() {
    super.initState();
    _pages = PageController(initialPage: widget.controller.currentIndex);
  }

  @override
  void dispose() {
    _pages.dispose();
    for (final t in _transforms.values) {
      t.dispose();
    }
    super.dispose();
  }

  TransformationController _transformFor(int index) {
    return _transforms.putIfAbsent(index, TransformationController.new);
  }

  void _onPageChanged(int index) {
    widget.controller.goToIndex(index);
    for (final entry in _transforms.entries) {
      if (entry.key != index) {
        entry.value.value = Matrix4.identity();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final paths = widget.controller.imagePaths;
    return AnimatedBuilder(
      animation: Listenable.merge([widget.controller, widget.editSession]),
      builder: (context, _) {
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: _pages,
                itemCount: paths.length,
                onPageChanged: _onPageChanged,
                itemBuilder: (context, index) {
                  final path = paths[index];
                  final grade = widget.editSession.adjustmentsFor(path);
                  final crop = widget.editSession.cropFor(path);
                  return InteractiveViewer(
                    transformationController: _transformFor(index),
                    minScale: 1,
                    maxScale: 5,
                    child: Center(
                      child: OrientedFilePreview(
                        path: path,
                        version: widget.controller.imageContentStamp(path),
                        fit: BoxFit.contain,
                        // Match warmup — full-res decode made first open crawl.
                        cacheWidth:
                            OrientedImageBytes.mobileFullscreenMaxWidth,
                        adjustments: grade.isNeutral ? null : grade,
                        viewCrop: crop.isFull ? null : crop,
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                top: MediaQuery.paddingOf(context).top + 8,
                right: 12,
                child: Material(
                  color: const Color(0xB3101418),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: () => Navigator.of(context).maybePop(),
                    borderRadius: BorderRadius.circular(10),
                    child: const SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: Icon(
                          PhosphorIconsRegular.x,
                          size: 18,
                          color: MobileDesign.text,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

String _wireLabel(CaptionV2Controller c) {
  final token = c.activeCaptionStyleToken.toLowerCase();
  if (token.contains('getty')) return 'Getty';
  if (token.contains('imagn')) return 'Imagn';
  if (token.contains('ap')) return 'AP';
  if (token.contains('cp') || token.contains('canadian')) return 'CP';
  final raw = c.activeCaptionStyleToken.trim();
  if (raw.isEmpty) return '';
  return raw[0].toUpperCase() + raw.substring(1);
}

String _shortDate(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[date.month - 1]} ${date.day}';
}

String _twelveHourTime(DateTime value) {
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute.toString().padLeft(2, '0');
  final second = value.second.toString().padLeft(2, '0');
  final suffix = value.hour >= 12 ? 'PM' : 'AM';
  return '$hour:$minute:$second $suffix';
}
