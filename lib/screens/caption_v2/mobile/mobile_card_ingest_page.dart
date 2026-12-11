import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/card_ingest_service.dart';
import '../../../utils/camera_ingest_bridge.dart';
import '../data/caption_v2_controller.dart';
import 'mobile_card_ingest_widgets.dart';
import 'mobile_card_review_page.dart';
import '../../../theme/ff_backdrop.dart';
import 'mobile_design.dart';
import 'mobile_glass.dart';

/// Card ingest: Files instructions, then a live list of locked photos.
class MobileCardIngestPage extends StatefulWidget {
  const MobileCardIngestPage({
    super.key,
    required this.controller,
    this.autoStart = false,
  });

  final CaptionV2Controller controller;

  /// Start importing right away (camera plug-in prompt already said yes).
  final bool autoStart;

  @override
  State<MobileCardIngestPage> createState() => _MobileCardIngestPageState();
}

class _MobileCardIngestPageState extends State<MobileCardIngestPage> {
  CardIngestResult? _result;
  var _running = false;

  /// Previews loaded by the review step, keyed by card source path; the
  /// import rows show them before (or instead of) the copied file.
  final _thumbCache = <String, Future<Uint8List?>>{};

  CaptionV2Controller get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onController);
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_start());
      });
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

  bool get _ios => !kIsWeb && Platform.isIOS;

  /// Only this visit's import (or one still running) shows the list. Items
  /// left on the controller by an earlier visit must not hide the Import
  /// button, or the page reopens stuck on the last import.
  bool get _showImport {
    if (_running || controller.cardIngestBusy) return true;
    final result = _result;
    return result != null && !result.cancelled && result.error == null;
  }

  void _close() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      navigator.maybePop();
    }
  }

  /// [showDeclined] opens the review even when nothing new is on the card,
  /// so photos declined earlier can still be imported.
  Future<void> _start({bool showDeclined = false}) async {
    if (_running || controller.cardIngestBusy) return;
    setState(() {
      _running = true;
      _result = null;
      _thumbCache.clear();
    });
    final result = await controller.ingestFromCard(
      forcePicker: _ios,
      alwaysReview: showDeclined,
      review: (request) async {
        if (!mounted) return null;
        return MobileCardReviewPage.open(
          context,
          request,
          thumbCache: _thumbCache,
        );
      },
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final showImport = _showImport;
    return PopScope(
      canPop: !_running,
      child: Scaffold(
        backgroundColor: MobileDesign.bg,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const Positioned.fill(child: FfBackdrop()),
            Column(
              children: [
                MobileSafeHeader(
                  height: 48,
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: _running ? null : _close,
                        icon: const Icon(
                          PhosphorIconsRegular.caretLeft,
                          color: MobileDesign.text,
                          size: 22,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          showImport ? 'Importing' : 'Camera or card',
                          style: MobileDesign.textStyle(
                            size: 16,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: showImport ? _importBody() : _instructions(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _instructions() {
    final error = _result?.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                Text(
                  _ios
                      ? 'Plug in your camera (turned on) or a card reader, then tap Import.'
                      : 'Choose the USB or SD card folder, then tap Open.',
                  style: MobileDesign.textStyle(
                    size: 15,
                    weight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Flo File comes back here and imports locked photos only. A photo already in this session is skipped.',
                  style: MobileDesign.textStyle(
                    size: 13,
                    weight: FontWeight.w500,
                    color: MobileDesign.textSecondary,
                    height: 1.35,
                  ),
                ),
                if (error != null && error.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  MobileGlassNotice(
                    message: error,
                    tone: MobileNoticeTone.error,
                  ),
                ],
                if (_ios)
                  ValueListenableBuilder<ConnectedCamera?>(
                    valueListenable: CameraIngestBridge.connected,
                    builder: (context, camera, _) {
                      if (camera != null) return const SizedBox.shrink();
                      return const Padding(
                        padding: EdgeInsets.only(top: 20),
                        child: CameraSetupGuideRow(),
                      );
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          MobileBarButton(
            label: _ios ? 'Import' : 'Choose card',
            primary: true,
            onTap: _running ? null : _start,
          ),
        ],
      ),
    );
  }

  Widget _importBody() {
    final items = controller.cardIngestItems
        .where((item) => item.phase != CardIngestItemPhase.skipped)
        .toList();
    final skipped = controller.cardIngestItems
        .where((item) => item.phase == CardIngestItemPhase.skipped)
        .length;
    final result = _result;
    final busy = _running || controller.cardIngestBusy;
    final failed =
        items.where((item) => item.phase == CardIngestItemPhase.failed).length;

    String summary;
    final source = controller.cardIngestSourceName;
    if (busy && items.isEmpty && skipped == 0) {
      summary = controller.cardIngestStatus ?? 'Reading locked photos…';
    } else if (result != null && result.error != null && items.isEmpty) {
      summary = result.error!;
    } else if (!busy && result != null && result.copied == 0 && failed > 0) {
      summary = failed == 1
          ? '1 photo could not be read'
          : '$failed photos could not be read';
      if (skipped > 0) summary += ' · $skipped already in session';
    } else if (!busy && result != null && result.copied == 0 && skipped > 0) {
      summary = skipped == 1
          ? 'That locked photo is already in this session'
          : 'Those $skipped locked photos are already in this session';
    } else if (!busy &&
        result != null &&
        result.copied == 0 &&
        result.declined > 0) {
      summary = result.declined == 1
          ? 'Nothing new to import · 1 declined photo'
          : 'Nothing new to import · ${result.declined} declined photos';
    } else if (!busy && result != null && result.matched == 0) {
      summary = source == null
          ? 'No locked photos on this card'
          : 'No locked photos on $source';
    } else if (!busy && result != null) {
      summary =
          'Imported ${result.copied} locked photo${result.copied == 1 ? '' : 's'}';
      if (failed > 0) summary += ' · $failed could not be read';
      if (skipped > 0) summary += ' · $skipped already in session';
      if (result.declined > 0) summary += ' · ${result.declined} declined';
    } else {
      final copied = items
          .where((item) => item.phase == CardIngestItemPhase.copied)
          .length;
      summary = skipped > 0
          ? 'Importing $copied · $skipped already in session'
          : 'Importing locked photos…';
    }

    final empty = !busy && result != null && items.isEmpty;
    return Column(
      children: [
        if (empty)
          Expanded(
            child: CardIngestResultCard(
              result: result,
              summary: summary,
              cameraSource: source,
              onSeeDeclined:
                  result.declined > 0 ? () => _start(showDeclined: true) : null,
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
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
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              itemCount: items.length,
              separatorBuilder: (context, index) => const SizedBox(height: 6),
              itemBuilder: (context, index) => _IngestRow(
                item: items[index],
                thumb: _thumbCache[items[index].sourcePath],
              ),
            ),
          ),
          if (!busy && (result?.declined ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: TextButton(
                onPressed: () => _start(showDeclined: true),
                child: Text(
                  'See declined photos (${result!.declined})',
                  style: MobileDesign.textStyle(
                    size: 14,
                    weight: FontWeight.w600,
                    color: MobileDesign.accentBright,
                  ),
                ),
              ),
            ),
        ],
        if (!busy)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: MobileBarButton(
                      label: failed > 0 ? 'Try again' : 'Import more',
                      onTap: _start,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: MobileBarButton(
                      label: 'Done',
                      primary: true,
                      onTap: _close,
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

class _IngestRow extends StatelessWidget {
  const _IngestRow({required this.item, this.thumb});

  final CardIngestItem item;

  /// Preview from the review step, shown until the copy lands on disk.
  final Future<Uint8List?>? thumb;

  Widget _thumbnail(String? path) {
    const placeholder = ColoredBox(
      color: Color(0x14FFFFFF),
      child: Icon(
        PhosphorIconsRegular.image,
        size: 18,
        color: MobileDesign.textMuted,
      ),
    );
    Widget fromThumb() {
      final future = thumb;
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

    if (path == null) return fromThumb();
    return Image.file(
      File(path),
      fit: BoxFit.contain,
      cacheWidth: 132,
      errorBuilder: (context, error, stackTrace) => fromThumb(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final path = item.destPath;
    final phase = item.phase;
    final String label;
    final Color color;
    switch (phase) {
      case CardIngestItemPhase.copying:
        label = 'Importing';
        color = MobileDesign.accentBright;
      case CardIngestItemPhase.copied:
        label = 'Imported';
        color = MobileDesign.ok;
      case CardIngestItemPhase.failed:
        label = 'Could not read';
        color = MobileDesign.danger;
      case CardIngestItemPhase.skipped:
        label = 'Already in session';
        color = MobileDesign.textMuted;
    }

    return MobileGlassTile(
      padding: const EdgeInsets.all(8),
      glow: phase == CardIngestItemPhase.copying
          ? MobileDesign.accentBright
          : null,
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 44,
              height: 44,
              child: ColoredBox(
                color: Colors.black,
                child: _thumbnail(path),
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
                if (phase == CardIngestItemPhase.failed &&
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
      ),
    );
  }
}
