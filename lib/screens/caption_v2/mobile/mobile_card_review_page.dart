import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/card_ingest_service.dart';
import 'mobile_design.dart';

/// Review step before a card/camera import: import every new locked photo,
/// or pick some. New photos left out are declined and not offered again;
/// the Declined tab shows them so they can still be imported.
class MobileCardReviewPage extends StatefulWidget {
  const MobileCardReviewPage({
    super.key,
    required this.request,
    this.thumbCache,
    this.verb = 'Import',
  });

  final CardReviewRequest request;

  /// What the primary button does: "Import" (card ingest) or "Send"
  /// (Tag → FTP).
  final String verb;

  /// Shared with the import list, so its rows reuse these previews.
  final Map<String, Future<Uint8List?>>? thumbCache;

  /// Pushes the review screen. Null when the user backs out.
  static Future<Set<String>?> open(
    BuildContext context,
    CardReviewRequest request, {
    Map<String, Future<Uint8List?>>? thumbCache,
    String verb = 'Import',
  }) {
    return Navigator.of(context).push<Set<String>>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MobileCardReviewPage(
          request: request,
          thumbCache: thumbCache,
          verb: verb,
        ),
      ),
    );
  }

  @override
  State<MobileCardReviewPage> createState() => _MobileCardReviewPageState();
}

class _MobileCardReviewPageState extends State<MobileCardReviewPage> {
  final _selected = <String>{};
  late final Map<String, Future<Uint8List?>> _thumbs =
      widget.thumbCache ?? <String, Future<Uint8List?>>{};
  late bool _showDeclined;

  CardReviewRequest get request => widget.request;
  String get _verb => widget.verb;
  String get _verbLower => _verb.toLowerCase();

  @override
  void initState() {
    super.initState();
    _showDeclined = request.fresh.isEmpty && request.declined.isNotEmpty;
    // New photos start selected: one tap imports them all.
    _selected.addAll(request.fresh.map((photo) => photo.sourcePath));
  }

  List<CardReviewPhoto> get _visible =>
      _showDeclined ? request.declined : request.fresh;

  int _selectedIn(List<CardReviewPhoto> photos) =>
      photos.where((photo) => _selected.contains(photo.sourcePath)).length;

  void _toggle(CardReviewPhoto photo) {
    setState(() {
      if (!_selected.remove(photo.sourcePath)) _selected.add(photo.sourcePath);
    });
  }

  void _selectAll() => setState(
        () => _selected.addAll(_visible.map((photo) => photo.sourcePath)),
      );

  void _selectNone() => setState(
        () => _selected.removeAll(_visible.map((photo) => photo.sourcePath)),
      );

  void _finish(Set<String> chosen) => Navigator.of(context).pop(chosen);

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      backgroundColor: MobileDesign.bg,
      body: Column(
        children: [
          MobileSafeHeader(
            height: 48,
            background: MobileDesign.bg,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Cancel',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(
                    PhosphorIconsRegular.x,
                    color: MobileDesign.text,
                    size: 22,
                  ),
                ),
                Expanded(
                  child: Text(
                    'Locked photos',
                    style: MobileDesign.textStyle(
                      size: 16,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
                if (visible.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Text(
                      '${_selectedIn(visible)} of ${visible.length}',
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
          if (request.declined.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text('New (${request.fresh.length})'),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Declined (${request.declined.length})'),
                    ),
                  ],
                  selected: {_showDeclined},
                  onSelectionChanged: (value) =>
                      setState(() => _showDeclined = value.first),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Text(
              _showDeclined
                  ? 'You skipped these before. Tap any you want, then $_verb.'
                  : 'Tap a photo to leave it out. Photos you don\'t $_verbLower are declined and won\'t be offered again (you can still find them under Declined).',
              style: MobileDesign.textStyle(
                size: 12.5,
                weight: FontWeight.w500,
                color: MobileDesign.textSecondary,
                height: 1.35,
              ),
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      _showDeclined
                          ? 'No declined photos'
                          : 'No new locked photos',
                      style: MobileDesign.textStyle(
                        size: 14,
                        weight: FontWeight.w600,
                        color: MobileDesign.textMuted,
                      ),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                    ),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final photo = visible[index];
                      return _ReviewTile(
                        photo: photo,
                        selected: _selected.contains(photo.sourcePath),
                        thumb: _thumbFor(photo),
                        onTap: () => _toggle(photo),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: _buttons(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buttons() {
    final visible = _visible;
    final selected = _selected.length;
    final selectedVisible = _selectedIn(visible);
    final allVisible = visible.isNotEmpty && selectedVisible == visible.length;

    // New tab with nothing picked: one tap declines them all.
    final skipAll = selected == 0 && !_showDeclined && request.fresh.isNotEmpty;
    final String importLabel;
    if (skipAll) {
      importLabel = 'Skip all';
    } else if (allVisible && selected == selectedVisible) {
      importLabel = '$_verb all ($selected)';
    } else {
      importLabel = '$_verb $selected';
    }

    return Row(
      children: [
        Expanded(
          child: MobileBarButton(
            label: 'Select none',
            onTap: selectedVisible == 0 ? null : _selectNone,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: MobileBarButton(
            label: 'Select all',
            onTap: allVisible || visible.isEmpty ? null : _selectAll,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: MobileBarButton(
            label: importLabel,
            primary: !skipAll,
            onTap: selected == 0 && !skipAll
                ? null
                : () => _finish(Set.of(_selected)),
          ),
        ),
      ],
    );
  }

  Future<Uint8List?>? _thumbFor(CardReviewPhoto photo) {
    final loader = request.thumbnail;
    if (loader == null) return null;
    return _thumbs.putIfAbsent(
        photo.sourcePath, () => loader(photo.sourcePath));
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    required this.photo,
    required this.selected,
    required this.thumb,
    required this.onTap,
  });

  final CardReviewPhoto photo;
  final bool selected;

  /// Native preview bytes; null means read [CardReviewPhoto.sourcePath].
  final Future<Uint8List?>? thumb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: MobileDesign.input,
      child: Center(
        child: Icon(
          PhosphorIconsRegular.image,
          size: 20,
          color: MobileDesign.textMuted,
        ),
      ),
    );
    final Widget image;
    final future = thumb;
    if (future == null) {
      image = Image.file(
        File(photo.sourcePath),
        fit: BoxFit.contain,
        cacheWidth: 300,
        errorBuilder: (context, error, stackTrace) => placeholder,
      );
    } else {
      image = FutureBuilder<Uint8List?>(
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

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Whole photo, letterboxed: never cropped.
            ColoredBox(color: Colors.black, child: image),
            if (selected)
              DecoratedBox(
                decoration: BoxDecoration(
                  border:
                      Border.all(color: MobileDesign.accentBright, width: 3),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? MobileDesign.accentBright
                      : Colors.black.withValues(alpha: 0.35),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                child: selected
                    ? const Icon(Icons.check, size: 14, color: Colors.white)
                    : null,
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(5, 10, 5, 3),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.6),
                    ],
                  ),
                ),
                child: Text(
                  photo.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MobileDesign.textStyle(
                    size: 10,
                    weight: FontWeight.w600,
                    color: Colors.white,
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

/// Bottom-bar button in the app's sheet style: chip-grey secondary, or the
/// blue gradient primary used by the photo grid's confirmations.
class MobileBarButton extends StatelessWidget {
  const MobileBarButton({
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final radius = BorderRadius.circular(14);
    final Color textColor;
    if (!enabled) {
      textColor = MobileDesign.textMuted;
    } else if (primary) {
      textColor = Colors.white;
    } else {
      textColor = MobileDesign.text;
    }
    return SizedBox(
      height: 52,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: primary && enabled ? null : MobileDesign.chip,
              gradient: primary && enabled
                  ? const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFF243848),
                        Color(0xFF15242E),
                        Color(0xFF0E181F),
                      ],
                      stops: [0, 0.6, 1],
                    )
                  : null,
              border: Border.all(
                color: primary && enabled
                    ? const Color(0xF24A7A96)
                    : MobileDesign.line2,
              ),
              boxShadow: primary && enabled
                  ? const [BoxShadow(color: Color(0x404A7A96), blurRadius: 18)]
                  : null,
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: MobileDesign.textStyle(
                      size: 15,
                      weight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
