import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/card_ingest_service.dart';
import '../data/caption_v2_controller.dart';
import 'mobile_design.dart';

/// Card ingest: Files instructions, then a live list of locked photos.
class MobileCardIngestPage extends StatefulWidget {
  const MobileCardIngestPage({super.key, required this.controller});

  final CaptionV2Controller controller;

  @override
  State<MobileCardIngestPage> createState() => _MobileCardIngestPageState();
}

class _MobileCardIngestPageState extends State<MobileCardIngestPage> {
  CardIngestResult? _result;
  var _running = false;

  CaptionV2Controller get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onController);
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

  bool get _showImport {
    if (controller.cardIngestItems.isNotEmpty) return true;
    final status = controller.cardIngestStatus ?? '';
    if (status.startsWith('Reading') || status.startsWith('Importing')) {
      return true;
    }
    if (status.startsWith('Looking')) return true;
    final result = _result;
    return result != null && !result.cancelled && result.error == null;
  }

  Future<void> _start() async {
    if (_running || controller.cardIngestBusy) return;
    setState(() {
      _running = true;
      _result = null;
    });
    final result = await controller.ingestFromCard(forcePicker: _ios);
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
        body: Column(
          children: [
            MobileSafeHeader(
              height: 48,
              background: MobileDesign.bg,
              child: Row(
                children: [
                  IconButton(
                    onPressed: _running ? null : () => Navigator.pop(context),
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
          Text(
            _ios
                ? 'Plug in your Canon, Nikon or Sony camera (turned on), or a card reader. For a card reader: in Files, tap Locations, select it, then tap Open on the card folder.'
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
            Text(
              error,
              style: MobileDesign.textStyle(
                size: 13,
                weight: FontWeight.w600,
                color: MobileDesign.danger,
                height: 1.35,
              ),
            ),
          ],
          const Spacer(),
          SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: _running ? null : _start,
              style: FilledButton.styleFrom(
                backgroundColor: MobileDesign.accentBright,
                foregroundColor: MobileDesign.bg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(_ios ? 'Import' : 'Choose card'),
            ),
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

    String summary;
    final source = controller.cardIngestSourceName;
    if (busy && items.isEmpty && skipped == 0) {
      summary = controller.cardIngestStatus ?? 'Reading locked photos…';
    } else if (result != null && result.error != null && items.isEmpty) {
      summary = result.error!;
    } else if (!busy && result != null && result.copied == 0 && skipped > 0) {
      summary = skipped == 1
          ? 'That locked photo is already in this session'
          : 'Those $skipped locked photos are already in this session';
    } else if (!busy && result != null && result.matched == 0) {
      summary = source == null
          ? 'No locked photos on this card'
          : 'No locked photos on $source';
    } else if (!busy && result != null) {
      summary = skipped > 0
          ? 'Imported ${result.copied} · $skipped already in session'
          : 'Imported ${result.copied} locked photo${result.copied == 1 ? '' : 's'}';
    } else {
      final copied = items
          .where((item) => item.phase == CardIngestItemPhase.copied)
          .length;
      summary = skipped > 0
          ? 'Importing $copied · $skipped already in session'
          : 'Importing locked photos…';
    }

    return Column(
      children: [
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
            itemBuilder: (context, index) => _IngestRow(item: items[index]),
          ),
        ),
        if (!busy)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                height: 48,
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileDesign.accentBright,
                    foregroundColor: MobileDesign.bg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Done'),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _IngestRow extends StatelessWidget {
  const _IngestRow({required this.item});

  final CardIngestItem item;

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

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: MobileDesign.chip,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MobileDesign.line),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 44,
              height: 44,
              child: path == null
                  ? const ColoredBox(
                      color: MobileDesign.input,
                      child: Icon(
                        PhosphorIconsRegular.image,
                        size: 18,
                        color: MobileDesign.textMuted,
                      ),
                    )
                  : Image.file(
                      File(path),
                      fit: BoxFit.cover,
                      cacheWidth: 132,
                      errorBuilder: (context, error, stackTrace) =>
                          const ColoredBox(
                        color: MobileDesign.input,
                      ),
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
