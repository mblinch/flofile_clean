import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/card_ingest_service.dart';
import '../../../services/cloud_folder_service.dart';
import '../../../services/tag_to_ftp_storage.dart';
import '../../../theme/ff_backdrop.dart';
import '../../../theme/ff_glass_sheen.dart';
import '../../../theme/ff_panel.dart';
import '../../../utils/camera_ingest_bridge.dart';
import '../../../utils/live_activity_bridge.dart';
import '../../../utils/native_file_picker.dart';
import '../data/caption_v2_controller.dart';
import 'mobile_camera_usb_guide.dart';
import 'mobile_card_ingest_widgets.dart';
import 'mobile_card_review_page.dart';
import 'mobile_design.dart';

/// Tag → FTP: copy only locked (tagged) photos off a camera / card and FTP
/// each one as soon as the copy finishes — no caption session needed.
///
/// Phone saves into `TagToFTP/YYYY-MM-DD`. Desktop asks where to save.
class TagToFtpPage extends StatefulWidget {
  const TagToFtpPage({super.key, required this.controller});

  final CaptionV2Controller controller;

  static Future<void> open(
    BuildContext context, {
    required CaptionV2Controller controller,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TagToFtpPage(controller: controller),
      ),
    );
  }

  @override
  State<TagToFtpPage> createState() => _TagToFtpPageState();
}

class _TagToFtpPageState extends State<TagToFtpPage> {
  /// This visit's batch; when reopened mid-batch, the controller's.
  CardIngestResult? _ownResult;
  var _follow = false;
  CardIngestResult? get _result =>
      _ownResult ?? (_follow ? controller.tagToFtpLastResult : null);
  set _result(CardIngestResult? value) {
    _ownResult = value;
    _follow = false;
  }

  String? _error;
  String? _destFolder;
  String? _lastDesktopFolder;
  var _running = false;

  /// Previews loaded by the review step, keyed by card source path; the
  /// progress rows show them until the copy lands on disk.
  final _thumbCache = <String, Future<Uint8List?>>{};

  /// "Also save to" cloud folder label (Dropbox / Google Drive), or null.
  String? _cloudName;
  var _cloudBusy = false;
  var _cloudCopied = 0;
  Map<String, String> _cloudFailed = const {};
  String? _cloudError;

  CaptionV2Controller get controller => widget.controller;

  bool get _ios => !kIsWeb && Platform.isIOS;
  bool get _phone => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  @override
  void initState() {
    super.initState();
    controller.addListener(_onController);
    _followRunningBatch();
    unawaited(CloudFolderService.savedName().then((name) {
      if (mounted) setState(() => _cloudName = name);
    }).catchError((Object _) {}));
    if (!_phone) {
      unawaited(TagToFtpStorage.lastDesktopFolder().then((path) {
        if (mounted) setState(() => _lastDesktopFolder = path);
      }));
    }
  }

  /// Backed out while a batch was copying or sending: pick it back up.
  void _followRunningBatch() {
    final last = controller.tagToFtpLastResult;
    final items = {
      for (final item in controller.cardIngestItems)
        if (item.destPath != null) item.destPath!,
    };
    final pending = last != null &&
        last.copiedPaths.isNotEmpty &&
        last.copiedPaths.every(items.contains) &&
        last.copiedPaths.any((path) => !controller.sentImages.contains(path));
    if (controller.tagToFtpRunning || pending) {
      _follow = true;
      _destFolder = controller.tagToFtpLastFolder;
    }
  }

  @override
  void dispose() {
    controller.removeListener(_onController);
    super.dispose();
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  List<String> get _copiedPaths => _result?.copiedPaths ?? const [];

  bool get _ftpBusy =>
      controller.transmitting &&
      _copiedPaths.any((path) => !controller.sentImages.contains(path));

  bool get _busy =>
      _running ||
      controller.cardIngestBusy ||
      controller.tagToFtpRunning ||
      _ftpBusy;

  List<String> get _unsent => [
        for (final path in _copiedPaths)
          if (!controller.sentImages.contains(path)) path,
      ];

  Future<void> _pickCloud() async {
    try {
      final name = await CloudFolderService.pick();
      if (name != null && mounted) {
        setState(() {
          _cloudName = name;
          _cloudError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _cloudError = 'Could not use that folder: $e');
      }
    }
  }

  Future<void> _clearCloud() async {
    await CloudFolderService.clear();
    if (mounted) setState(() => _cloudName = null);
  }

  /// Copy into the cloud folder alongside FTP — never blocks the send.
  Future<void> _mirrorToCloud(List<String> paths) async {
    if (_cloudName == null || paths.isEmpty) return;
    setState(() {
      _cloudBusy = true;
      _cloudError = null;
    });
    Map<String, String> failed;
    try {
      failed = await CloudFolderService.copyFiles(
        paths,
        subfolder: TagToFtpStorage.cloudSubfolder(),
      );
    } catch (e) {
      failed = {for (final path in paths) path: e.toString()};
    }
    if (!mounted) return;
    setState(() {
      _cloudBusy = false;
      final done = paths.length - failed.length;
      _cloudCopied += done;
      _cloudFailed = {
        for (final entry in _cloudFailed.entries)
          if (!paths.contains(entry.key)) entry.key: entry.value,
        ...failed,
      };
    });
  }

  /// [showDeclined] opens the review even when nothing new is on the card,
  /// so photos declined earlier can still be sent. [sameFolder] reuses this
  /// visit's folder (Ingest more) instead of asking again on desktop.
  Future<void> _start({
    bool showDeclined = false,
    bool sameFolder = false,
  }) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _result = null;
      _cloudCopied = 0;
      _cloudFailed = const {};
      _cloudError = null;
      _thumbCache.clear();
    });

    final problem = await controller.tagToFtpProblem();
    if (problem != null) {
      if (mounted) setState(() => _error = problem);
      return;
    }

    String? dest;
    if (sameFolder && _destFolder != null && !_phone) {
      dest = _destFolder;
    } else if (_phone) {
      dest = await TagToFtpStorage.ensurePhoneDatedFolder();
    } else {
      dest = await NativeFilePicker.pickDirectory(
        initialDirectory: _lastDesktopFolder,
        dialogTitle: 'Where should Tag → FTP save the photos?',
      );
      if (dest == null || dest.isEmpty) return;
      await TagToFtpStorage.rememberDesktopFolder(dest);
      _lastDesktopFolder = dest;
    }
    if (!mounted) return;

    setState(() {
      _destFolder = dest;
      _running = true;
    });
    final result = await controller.ingestTagsAndFtp(
      destFolder: dest!,
      forcePicker: _ios,
      alwaysReview: showDeclined,
      review: (request) async {
        if (!mounted) return null;
        return MobileCardReviewPage.open(
          context,
          request,
          thumbCache: _thumbCache,
          verb: 'Send',
        );
      },
    );
    if (!mounted) {
      // Backed out while copying: still save to the cloud folder.
      final cloud = _cloudName;
      if (cloud != null && result != null && result.copiedPaths.isNotEmpty) {
        unawaited(CloudFolderService.copyFiles(
          result.copiedPaths,
          subfolder: TagToFtpStorage.cloudSubfolder(),
        ).then((_) {}, onError: (Object _) {}));
      }
      return;
    }
    setState(() {
      _running = false;
      _result = result;
      if (result != null && result.error != null) _error = result.error;
    });
    if (result != null && result.copiedPaths.isNotEmpty) {
      unawaited(_mirrorToCloud(result.copiedPaths));
    }
  }

  Future<void> _retry() async {
    final unsent = _unsent;
    if (unsent.isEmpty || _busy) return;
    final problem = await controller.tagToFtpProblem();
    if (problem != null) {
      if (mounted) setState(() => _error = problem);
      return;
    }
    await controller.retryTagToFtp(unsent);
  }

  bool get _showProgress {
    if (_running || controller.cardIngestBusy) return true;
    if (_follow && controller.tagToFtpRunning) return true;
    final result = _result;
    return result != null && !result.cancelled && result.error == null;
  }

  @override
  Widget build(BuildContext context) {
    final showProgress = _showProgress;
    Widget body = showProgress ? _progressBody() : _instructions();
    if (!_phone) {
      body = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: body,
        ),
      );
    }
    // Leaving never stops a batch: copying and FTP run in the controller.
    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: MobileDesign.bg,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // The app's colour-washed backdrop; the glass cards blur it.
            const Positioned.fill(child: FfBackdrop()),
            Column(
              children: [
                MobileSafeHeader(
                  height: 48,
                  child: Row(
                    children: [
                      // Mac: clear the window's close / minimise / zoom buttons.
                      if (!kIsWeb && Platform.isMacOS)
                        const SizedBox(width: 72),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          PhosphorIconsRegular.caretLeft,
                          color: MobileDesign.text,
                          size: 22,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          'Tag → FTP',
                          style: MobileDesign.textStyle(
                            size: 16,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// No scrollbar gutter: it would leave the cards short on the right.
  Widget _noBar(BuildContext context, Widget child) => ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: child,
      );

  /// Tint the frosted panels on this page pick up.
  static const _glassTint = Color(0xFF1C3242);

  /// Small see-through tile (no blur of its own, so long lists stay cheap):
  /// a milky fill with the frosted sheen and rim painted over it.
  Widget _glassTile({
    required Widget child,
    Color? glow,
    EdgeInsetsGeometry? padding,
    double radius = 12,
  }) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: glow == null
            ? Colors.white.withValues(alpha: 0.06)
            : Color.alphaBlend(
                glow.withValues(alpha: 0.14),
                Colors.white.withValues(alpha: 0.05),
              ),
        borderRadius: BorderRadius.circular(radius),
        border: glow == null
            ? null
            : Border.all(color: glow.withValues(alpha: 0.5)),
      ),
      child: CustomPaint(
        foregroundPainter: glow == null ? FfGlassSheen(radius: radius) : null,
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
  }

  Widget _instructions() {
    final error = _error;
    Widget hero;
    if (_ios) {
      hero = ValueListenableBuilder<ConnectedCamera?>(
        valueListenable: CameraIngestBridge.connected,
        builder: (context, camera, _) => _CameraHero(
          connected: camera != null,
          title: camera?.name ?? 'Plug in your camera',
          subtitle: camera != null ? null : 'Turn it on, or use a card reader.',
          icon: PhosphorIconsRegular.camera,
          onStart: camera != null && !_busy ? () => unawaited(_start()) : null,
          onHelp: camera != null
              ? null
              : () => MobileCameraUsbGuidePage.open(context),
        ),
      );
    } else {
      hero = _CameraHero(
        connected: false,
        title: 'Insert your card',
        subtitle: !kIsWeb && Platform.isMacOS
            ? 'Flo File finds it on its own, or asks you to choose it.'
            : 'Or choose its folder when asked.',
        icon: PhosphorIconsRegular.hardDrive,
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => _noBar(
                context,
                SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FfPanel(
                          color: _glassTint,
                          radius: 24,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 14, 12, 22),
                            child: hero,
                          ),
                        ),
                        if (error != null && error.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          _errorBox(error),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          _cloudSetting(),
          const SizedBox(height: 12),
          if (_ios)
            ValueListenableBuilder<ConnectedCamera?>(
              valueListenable: CameraIngestBridge.connected,
              builder: (context, camera, _) => _primaryButton(
                label: camera == null ? 'Ingest & FTP' : 'Start Ingest & FTP',
                onPressed: _busy ? null : () => unawaited(_start()),
              ),
            )
          else
            _primaryButton(
              label: _phone ? 'Ingest & FTP' : 'Choose folder & start',
              onPressed: _busy ? null : () => unawaited(_start()),
            ),
        ],
      ),
    );
  }

  Widget _errorBox(String error) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: MobileDesign.errorBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            PhosphorIconsRegular.warningCircle,
            size: 18,
            color: MobileDesign.errorFg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error,
              style: MobileDesign.textStyle(
                size: 13,
                weight: FontWeight.w600,
                color: MobileDesign.errorFg,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _progressBody() {
    final items = controller.cardIngestItems
        .where((item) => item.phase != CardIngestItemPhase.skipped)
        .toList();
    final skipped = controller.cardIngestItems
        .where((item) => item.phase == CardIngestItemPhase.skipped)
        .length;
    final result = _result;
    final ingesting =
        _running || controller.cardIngestBusy || controller.tagToFtpRunning;
    final copied = _copiedPaths;
    final sent =
        copied.where((path) => controller.sentImages.contains(path)).length;
    final unsent = _unsent;
    final ftpBusy = _ftpBusy;
    final failed =
        items.where((item) => item.phase == CardIngestItemPhase.failed).length;
    final declined = result?.declined ?? 0;

    String summary;
    if (ingesting && items.isEmpty && skipped == 0) {
      summary = controller.cardIngestStatus ?? 'Reading locked photos…';
    } else if (ingesting) {
      final done = items
          .where((item) => item.phase == CardIngestItemPhase.copied)
          .length;
      summary = 'Copying $done of ${items.length}'
          '${skipped > 0 ? ' · $skipped already done' : ''}';
    } else if (result != null && copied.isEmpty) {
      if (result.matched == 0) {
        final source = controller.cardIngestSourceName;
        summary = source == null
            ? 'No locked photos on this card'
            : 'No locked photos on $source';
      } else if (failed > 0) {
        summary = failed == 1
            ? '1 photo could not be read'
            : '$failed photos could not be read';
        if (skipped > 0) summary += ' · $skipped already done';
      } else if (skipped == 0 && declined > 0) {
        summary = declined == 1
            ? 'Nothing new to send · 1 declined photo'
            : 'Nothing new to send · $declined declined photos';
      } else {
        summary = skipped == 1
            ? 'That locked photo was already copied and sent'
            : 'All $skipped locked photos were already copied and sent';
        if (declined > 0) summary += ' · $declined declined';
      }
    } else if (ftpBusy) {
      summary = 'FTP $sent of ${copied.length} sent'
          '${controller.transmitStatus == null ? '' : ' · ${controller.transmitStatus}'}';
    } else if (unsent.isEmpty) {
      summary =
          'Sent all ${copied.length} photo${copied.length == 1 ? '' : 's'}'
          '${skipped > 0 ? ' · $skipped already done' : ''}';
    } else {
      summary = 'Sent $sent of ${copied.length} · ${unsent.length} not sent';
    }
    if (!ingesting && copied.isNotEmpty) {
      if (failed > 0) summary += ' · $failed could not be read';
      if (declined > 0) summary += ' · $declined declined';
    }

    final dest = _destFolder;
    final busy = _busy;
    final empty = !ingesting && result != null && items.isEmpty;
    void seeDeclined() =>
        unawaited(_start(showDeclined: true, sameFolder: true));

    return Column(
      children: [
        if (empty)
          Expanded(
            child: CardIngestResultCard(
              result: result,
              summary: summary,
              cameraSource: controller.cardIngestSourceName,
              onSeeDeclined: declined > 0 ? seeDeclined : null,
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            child: _sendHeader(items),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Row(
              children: [
                if (busy)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileDesign.accentBright,
                    ),
                  ),
                if (busy) const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    summary,
                    style: MobileDesign.textStyle(
                      size: 13,
                      weight: FontWeight.w600,
                      color: MobileDesign.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (dest != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _phone
                      ? 'Saved in ${TagToFtpStorage.phoneDatedLabel()}'
                      : 'Saved in $dest',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MobileDesign.textStyle(
                    size: 11.5,
                    weight: FontWeight.w500,
                    color: MobileDesign.textMuted,
                  ),
                ),
              ),
            ),
          ValueListenableBuilder<String?>(
            valueListenable: LiveActivityBridge.problem,
            builder: (context, problem, _) => problem == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Text(
                      problem,
                      style: MobileDesign.textStyle(
                        size: 11.5,
                        weight: FontWeight.w600,
                        color: MobileDesign.warm,
                      ),
                    ),
                  ),
          ),
          if (_cloudName != null && (copied.isNotEmpty || _cloudBusy))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: _cloudStatus(copied.length),
            ),
          Expanded(
            child: _noBar(
              context,
              ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                itemCount: items.length,
                separatorBuilder: (context, index) => const SizedBox(height: 6),
                itemBuilder: (context, index) =>
                    _row(items[index], ftpBusy: ftpBusy),
              ),
            ),
          ),
          if (!busy && declined > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: TextButton(
                onPressed: seeDeclined,
                child: Text(
                  'See declined photos ($declined)',
                  style: MobileDesign.textStyle(
                    size: 14,
                    weight: FontWeight.w600,
                    color: MobileDesign.accentBright,
                  ),
                ),
              ),
            ),
        ],
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                if (ftpBusy)
                  Expanded(
                    child: _secondaryButton(
                      label: 'Stop FTP',
                      onPressed: controller.cancelFtp,
                    ),
                  )
                else if (!ingesting && unsent.isNotEmpty) ...[
                  Expanded(
                    child: _secondaryButton(
                      label: 'Send ${unsent.length} again',
                      onPressed: () => unawaited(_retry()),
                    ),
                  ),
                  const SizedBox(width: 10),
                ] else if (!busy) ...[
                  Expanded(
                    child: _secondaryButton(
                      label: failed > 0 ? 'Try again' : 'Ingest more',
                      onPressed: () => unawaited(_start(sameFolder: true)),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                if (!busy)
                  Expanded(
                    child: _primaryButton(
                      label: 'Done',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Sending / Sent / Failed counts with a batch bar that fills as photos
  /// upload.
  Widget _sendHeader(List<CardIngestItem> items) {
    var sending = 0;
    var sent = 0;
    var failed = 0;
    var progressSum = 0.0;
    for (final item in items) {
      final path = item.destPath;
      switch (item.phase) {
        case CardIngestItemPhase.failed:
          failed++;
        case CardIngestItemPhase.skipped:
          break;
        case CardIngestItemPhase.copying:
          sending++;
        case CardIngestItemPhase.copied:
          if (path != null && controller.sentImages.contains(path)) {
            sent++;
            progressSum += 1;
          } else if (path != null &&
              controller.ftpActiveProgress.containsKey(path)) {
            sending++;
            progressSum += controller.ftpActiveProgress[path]!;
          } else if (path != null && controller.ftpFailedPath(path)) {
            failed++;
          } else if (_ftpBusy || _running || controller.cardIngestBusy) {
            sending++;
          } else {
            failed++;
          }
      }
    }
    final total = sending + sent + failed;
    final overall = total == 0 ? 0.0 : progressSum / total;

    Widget tile(String label, int count, Color color, IconData icon) {
      final active = count > 0;
      return Expanded(
        child: _glassTile(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          glow: active ? color : null,
          radius: 14,
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 14,
                    color: active ? color : MobileDesign.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: MobileDesign.textStyle(
                      size: 12,
                      weight: FontWeight.w600,
                      color: active ? color : MobileDesign.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '$count',
                style: MobileDesign.textStyle(
                  size: 22,
                  weight: FontWeight.w700,
                  color: active ? MobileDesign.text : MobileDesign.textMuted,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            tile('Sending', sending, MobileDesign.accentBright,
                PhosphorIconsRegular.arrowUp),
            const SizedBox(width: 8),
            tile('Sent', sent, MobileDesign.ok,
                PhosphorIconsRegular.checkCircle),
            const SizedBox(width: 8),
            tile('Failed', failed, MobileDesign.danger,
                PhosphorIconsRegular.warningCircle),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: overall),
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOut,
            builder: (context, value, _) => LinearProgressIndicator(
              value: value,
              minHeight: 6,
              backgroundColor: MobileDesign.line,
              color: failed > 0 && sending == 0
                  ? MobileDesign.danger
                  : (sending == 0 && total > 0
                      ? MobileDesign.ok
                      : MobileDesign.accentBright),
            ),
          ),
        ),
      ],
    );
  }

  Widget _cloudSetting() {
    final name = _cloudName;
    return FfPanel(
      color: _glassTint,
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  PhosphorIconsRegular.cloudArrowUp,
                  size: 18,
                  color: MobileDesign.accentBright,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Also save to',
                        style: MobileDesign.textStyle(
                          size: 11,
                          weight: FontWeight.w600,
                          color: MobileDesign.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        name ?? 'Off · Dropbox or Google Drive',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MobileDesign.textStyle(
                          size: 13.5,
                          weight: FontWeight.w600,
                          color: name == null
                              ? MobileDesign.textSecondary
                              : MobileDesign.text,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : () => unawaited(_pickCloud()),
                  child: Text(name == null ? 'Choose' : 'Change'),
                ),
                if (name != null)
                  TextButton(
                    onPressed: _busy ? null : () => unawaited(_clearCloud()),
                    child: const Text('Off'),
                  ),
              ],
            ),
            if (name != null) ...[
              const SizedBox(height: 4),
              Text(
                'Copies go into ${TagToFtpStorage.cloudSubfolder()} there. '
                'The ${_providerWord(name)} app uploads them.',
                style: MobileDesign.textStyle(
                  size: 11.5,
                  weight: FontWeight.w500,
                  color: MobileDesign.textMuted,
                  height: 1.3,
                ),
              ),
            ],
            if (_cloudError != null) ...[
              const SizedBox(height: 6),
              Text(
                _cloudError!,
                style: MobileDesign.textStyle(
                  size: 12,
                  weight: FontWeight.w600,
                  color: MobileDesign.danger,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _providerWord(String name) {
    final lower = name.toLowerCase();
    if (lower.startsWith('dropbox')) return 'Dropbox';
    if (lower.startsWith('google drive')) return 'Google Drive';
    if (lower.startsWith('icloud')) return 'iCloud Drive';
    return 'cloud';
  }

  Widget _cloudStatus(int total) {
    final name = _cloudName!;
    final failed = _cloudFailed;
    final String text;
    final Color color;
    if (_cloudBusy) {
      text = '$name: copying…';
      color = MobileDesign.textSecondary;
    } else if (failed.isNotEmpty) {
      final first = failed.values.first;
      text = '$name: ${failed.length} not copied — $first';
      color = MobileDesign.danger;
    } else if (_cloudCopied > 0) {
      text = '$name: $_cloudCopied of $total copied';
      color = MobileDesign.ok;
    } else {
      text = '$name: waiting';
      color = MobileDesign.textSecondary;
    }
    return Row(
      children: [
        const Icon(
          PhosphorIconsRegular.cloudArrowUp,
          size: 15,
          color: MobileDesign.textMuted,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MobileDesign.textStyle(
              size: 12,
              weight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
        if (!_cloudBusy && failed.isNotEmpty)
          TextButton(
            onPressed: () => unawaited(_mirrorToCloud(failed.keys.toList())),
            child: const Text('Retry'),
          ),
      ],
    );
  }

  Widget _row(CardIngestItem item, {required bool ftpBusy}) {
    final path = item.destPath;
    String label;
    Color color;
    switch (item.phase) {
      case CardIngestItemPhase.copying:
        label = 'Copying';
        color = MobileDesign.accentBright;
      case CardIngestItemPhase.failed:
        label = 'Could not read';
        color = MobileDesign.danger;
      case CardIngestItemPhase.skipped:
        label = 'Already done';
        color = MobileDesign.textMuted;
      case CardIngestItemPhase.copied:
        final progress =
            path == null ? null : controller.ftpActiveProgress[path];
        if (path != null && controller.sentImages.contains(path)) {
          label = 'Sent';
          color = MobileDesign.ok;
        } else if (progress != null) {
          label = 'Sending ${(progress * 100).round()}%';
          color = MobileDesign.accentBright;
        } else if (path != null && controller.ftpFailedPath(path)) {
          label = 'Failed';
          color = MobileDesign.danger;
        } else if (ftpBusy || _running) {
          label = 'Queued';
          color = MobileDesign.textSecondary;
        } else {
          label = 'Not sent';
          color = MobileDesign.danger;
        }
    }

    // The row itself fills left → right as the photo uploads.
    final sent = path != null && controller.sentImages.contains(path);
    final uploading = path == null ? null : controller.ftpActiveProgress[path];
    final double fill = sent ? 1.0 : (uploading ?? 0.0);
    final fillColor = sent
        ? MobileDesign.ok.withValues(alpha: 0.14)
        : MobileDesign.accentBright.withValues(alpha: 0.22);

    return _glassTile(
      glow: uploading != null ? MobileDesign.accentBright : null,
      child: Stack(
        children: [
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: fill),
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOut,
              builder: (context, value, _) => FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value.clamp(0.0, 1.0),
                child: ColoredBox(color: fillColor),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: _rowContent(item, label: label, color: color),
          ),
        ],
      ),
    );
  }

  Widget _rowContent(
    CardIngestItem item, {
    required String label,
    required Color color,
  }) {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 44,
            height: 44,
            child: ColoredBox(
              color: Colors.black,
              child: _thumbnail(item),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileDesign.textStyle(
                  size: 13,
                  weight: FontWeight.w600,
                ),
              ),
              if (item.phase == CardIngestItemPhase.failed &&
                  (item.error ?? '').isNotEmpty) ...[
                const SizedBox(height: 2),
                SelectableText(
                  item.error!,
                  maxLines: 6,
                  style: MobileDesign.textStyle(
                    size: 10.5,
                    weight: FontWeight.w500,
                    color: MobileDesign.textSecondary,
                    height: 1.3,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: MobileDesign.textStyle(
            size: 12,
            weight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  /// The copied file once it lands, else the review step's preview.
  Widget _thumbnail(CardIngestItem item) {
    const placeholder = ColoredBox(
      color: MobileDesign.input,
      child: Icon(
        PhosphorIconsRegular.image,
        size: 18,
        color: MobileDesign.textMuted,
      ),
    );
    Widget fromThumb() {
      final future = _thumbCache[item.sourcePath];
      if (future == null) return placeholder;
      return FutureBuilder<Uint8List?>(
        future: future,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null || bytes.isEmpty) return placeholder;
          return Image.memory(
            bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => placeholder,
          );
        },
      );
    }

    final path = item.destPath;
    if (path == null) return fromThumb();
    return Image.file(
      File(path),
      fit: BoxFit.contain,
      cacheWidth: 132,
      errorBuilder: (context, error, stackTrace) => fromThumb(),
    );
  }

  Widget _primaryButton({
    required String label,
    required VoidCallback? onPressed,
  }) =>
      MobileBarButton(label: label, primary: true, onTap: onPressed);

  Widget _secondaryButton({
    required String label,
    required VoidCallback? onPressed,
  }) =>
      MobileBarButton(label: label, onTap: onPressed);
}

/// The start screen's centerpiece: a big camera mark that breathes while
/// waiting and pulses green once a camera is plugged in, with the
/// "tagged photos only" rule built in as a lock badge and chip.
class _CameraHero extends StatefulWidget {
  const _CameraHero({
    required this.connected,
    required this.title,
    required this.icon,
    this.subtitle,
    this.onHelp,
    this.onStart,
  });

  final bool connected;
  final String title;
  final String? subtitle;
  final IconData icon;

  /// "Camera not showing up?" — opens the setup guide.
  final VoidCallback? onHelp;

  /// Tapping the glowing camera starts Ingest & FTP (only while connected).
  final VoidCallback? onStart;

  @override
  State<_CameraHero> createState() => _CameraHeroState();
}

class _CameraHeroState extends State<_CameraHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();

  var _pressed = false;

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// The camera core as a button while [_CameraHero.onStart] is set: it
  /// dips on press and starts Ingest & FTP on release.
  Widget _tappable({required Widget child}) {
    final onStart = widget.onStart;
    if (onStart == null) return child;
    return Semantics(
      button: true,
      label: 'Start Ingest and FTP',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.mediumImpact();
          onStart();
        },
        child: AnimatedScale(
          scale: _pressed ? 0.92 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.connected;
    final tint = connected ? MobileDesign.ok : MobileDesign.accentBright;
    const core = 128.0;
    const stage = 220.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: stage,
          height: stage,
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (context, child) {
              // Two rings radiating out of the core, half a cycle apart.
              Widget ring(double phase) {
                final t = (_pulse.value + phase) % 1.0;
                final size = core + (stage - core) * t;
                final strength = connected ? 0.55 : 0.22;
                return Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: tint.withValues(alpha: strength * (1 - t)),
                      width: connected ? 2 : 1.2,
                    ),
                  ),
                );
              }

              return Stack(
                alignment: Alignment.center,
                children: [ring(0), ring(0.5), child!],
              );
            },
            child: _tappable(
              child: SizedBox(
                width: core,
                height: core,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 400),
                      width: core,
                      height: core,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            tint.withValues(alpha: connected ? 0.30 : 0.18),
                            Colors.white.withValues(alpha: 0.05),
                          ],
                        ),
                        border: Border.all(
                          color: tint.withValues(alpha: connected ? 0.8 : 0.4),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color:
                                tint.withValues(alpha: connected ? 0.35 : 0.1),
                            blurRadius: 32,
                          ),
                        ],
                      ),
                      child: Icon(
                        widget.icon,
                        size: 52,
                        color: connected ? MobileDesign.text : tint,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          widget.title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: MobileDesign.textStyle(size: 24, weight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (connected) ...[
          const CameraStatusPill(
            name: '',
            connected: true,
            text: 'Connected',
          ),
          if (widget.onStart != null) ...[
            const SizedBox(height: 10),
            Text(
              'Tap the camera to ingest & FTP',
              textAlign: TextAlign.center,
              style: MobileDesign.textStyle(
                size: 13,
                weight: FontWeight.w600,
                color: MobileDesign.ok,
              ),
            ),
          ],
        ] else if (widget.subtitle != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              widget.subtitle!,
              textAlign: TextAlign.center,
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w500,
                color: MobileDesign.textSecondary,
                height: 1.35,
              ),
            ),
          ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
          decoration: BoxDecoration(
            color: MobileDesign.gold.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: MobileDesign.gold.withValues(alpha: 0.45),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                PhosphorIconsFill.key,
                size: 15,
                color: MobileDesign.gold,
              ),
              const SizedBox(width: 7),
              Text(
                'Tagged photos only',
                style: MobileDesign.textStyle(
                  size: 13.5,
                  weight: FontWeight.w700,
                  color: MobileDesign.gold,
                ),
              ),
            ],
          ),
        ),
        if (widget.onHelp != null) ...[
          const SizedBox(height: 14),
          TextButton(
            onPressed: widget.onHelp,
            child: Text(
              'Camera not showing up?',
              style: MobileDesign.textStyle(
                size: 14,
                weight: FontWeight.w600,
                color: MobileDesign.accentBright,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
