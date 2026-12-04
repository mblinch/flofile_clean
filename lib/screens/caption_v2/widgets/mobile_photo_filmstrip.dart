import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../photo_edit/photo_edit_session.dart';
import '../../../theme/ff_tokens.dart';
import '../../../widgets/oriented_file_preview.dart';
import '../data/caption_v2_controller.dart';
import '../mobile/mobile_design.dart';
import 'frame_status_dot.dart';

/// Horizontal frame strip under the mobile photo. Edit mode covers this.
class MobilePhotoFilmstrip extends StatefulWidget {
  const MobilePhotoFilmstrip({
    super.key,
    required this.controller,
    this.editSession,
    this.editStyle = false,
    this.compact = false,
    this.onViewAll,
  });

  final CaptionV2Controller controller;
  final PhotoEditSession? editSession;

  /// Edit Photo chrome: slide-mount thumbs + gold dirty dots.
  final bool editStyle;

  /// Caption workspace filmstrip: 42×42 thumbs + status dots + All button.
  final bool compact;

  /// Opens the full photo grid (compact mode only).
  final VoidCallback? onViewAll;

  static const double height = 76;
  static const double itemExtent = 72;
  static const double editMount = 76;
  static const double compactThumb = 42;
  static const double compactGap = 5;
  static const double compactHeight = 42;

  @override
  State<MobilePhotoFilmstrip> createState() => _MobilePhotoFilmstripState();
}

class _MobilePhotoFilmstripState extends State<MobilePhotoFilmstrip> {
  final ScrollController _scroll = ScrollController();
  int _lastIndex = -1;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onFrame);
    widget.editSession?.addListener(_onFrame);
    _lastIndex = widget.controller.currentIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  @override
  void didUpdateWidget(covariant MobilePhotoFilmstrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onFrame);
      widget.controller.addListener(_onFrame);
    }
    if (oldWidget.editSession != widget.editSession) {
      oldWidget.editSession?.removeListener(_onFrame);
      widget.editSession?.addListener(_onFrame);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onFrame);
    widget.editSession?.removeListener(_onFrame);
    _scroll.dispose();
    super.dispose();
  }

  void _onFrame() {
    final index = widget.controller.currentIndex;
    if (index != _lastIndex) {
      _lastIndex = index;
      _reveal(animate: true);
      return;
    }
    if (mounted) setState(() {});
  }

  double get _stride {
    if (widget.compact) {
      return MobilePhotoFilmstrip.compactThumb + MobilePhotoFilmstrip.compactGap;
    }
    return widget.editStyle
        ? MobilePhotoFilmstrip.editMount + 6
        : MobilePhotoFilmstrip.itemExtent + 6;
  }

  void _reveal({required bool animate}) {
    if (!_scroll.hasClients) return;
    final target = (widget.controller.currentIndex * _stride)
        .clamp(0.0, _scroll.position.maxScrollExtent);
    if (animate) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  Color? _compactDotColor(String path) {
    final state = widget.controller.frameStateFor(path);
    if (state == FrameState.sent) return MobileDesign.ok;
    if (state == FrameState.saved) return MobileDesign.captionedWord;
    if (widget.controller.isFromCard(path)) return MobileDesign.newWord;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<FfTokens>() ?? FfTokens.dark;
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.controller,
        if (widget.editSession != null) widget.editSession!,
      ]),
      builder: (context, _) {
        final paths = widget.controller.imagePaths;
        if (paths.isEmpty) return const SizedBox.shrink();
        final current = widget.controller.currentIndex;
        final editStyle = widget.editStyle;
        final compact = widget.compact && !editStyle;

        if (compact) {
          return SizedBox(
            height: MobilePhotoFilmstrip.compactHeight,
            child: Row(
              children: [
                Expanded(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      scrollbars: false,
                    ),
                    child: ListView.builder(
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      itemExtent: MobilePhotoFilmstrip.compactThumb +
                          MobilePhotoFilmstrip.compactGap,
                      itemCount: paths.length,
                      itemBuilder: (context, index) {
                        final path = paths[index];
                        final selected = index == current;
                        final dot = _compactDotColor(path);
                        return Padding(
                          padding: const EdgeInsets.only(
                            right: MobilePhotoFilmstrip.compactGap,
                          ),
                          child: GestureDetector(
                            onTap: () =>
                                widget.controller.goToIndex(index),
                            child: Opacity(
                              opacity: selected ? 1 : 0.72,
                              child: SizedBox(
                                width: MobilePhotoFilmstrip.compactThumb,
                                height: MobilePhotoFilmstrip.compactThumb,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: OrientedFilePreview(
                                        path: path,
                                        version: widget.controller
                                            .imageContentStamp(path),
                                        fit: BoxFit.cover,
                                        cacheWidth: 126,
                                      ),
                                    ),
                                    if (selected)
                                      const IgnorePointer(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.all(
                                              Radius.circular(6),
                                            ),
                                            border: Border.fromBorderSide(
                                              BorderSide(
                                                color: MobileDesign.text,
                                                width: 2,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (dot != null)
                                      Positioned(
                                        right: 3,
                                        bottom: 3,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: dot,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: const Color(0xD90B0E10),
                                              width: 1.5,
                                            ),
                                          ),
                                          child: const SizedBox(
                                            width: 7,
                                            height: 7,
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
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Material(
                  color: MobileDesign.accentSoft,
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    onTap: widget.onViewAll,
                    borderRadius: BorderRadius.circular(9),
                    child: Ink(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: MobileDesign.accentEdge),
                      ),
                      child: SizedBox(
                        height: MobilePhotoFilmstrip.compactHeight,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                PhosphorIconsRegular.squaresFour,
                                size: 16,
                                color: MobileDesign.accentBright,
                              ),
                              Text(
                                'All ${paths.length}',
                                style: MobileDesign.textStyle(
                                  size: 10,
                                  weight: FontWeight.w700,
                                  letterSpacing: 0.02,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final h = constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : MobilePhotoFilmstrip.height;
            if (editStyle) {
              return SizedBox(
                height: h,
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(
                    scrollbars: false,
                  ),
                  child: ListView.builder(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    itemExtent: MobilePhotoFilmstrip.editMount + 6,
                    itemCount: paths.length,
                    itemBuilder: (context, index) {
                      final path = paths[index];
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _EditFilmstripThumb(
                          path: path,
                          version:
                              widget.controller.imageContentStamp(path),
                          selected: index == current,
                          dirty:
                              widget.editSession?.isDirty(path) ?? false,
                          onTap: () => widget.controller.goToIndex(index),
                        ),
                      );
                    },
                  ),
                ),
              );
            }
            final gap = 6.0;
            final extent =
                (h - 4).clamp(48.0, MobilePhotoFilmstrip.itemExtent);
            return SizedBox(
              height: h,
              child: ListView.builder(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                itemExtent: extent + gap,
                itemCount: paths.length,
                itemBuilder: (context, index) {
                  final path = paths[index];
                  final selected = index == current;
                  return Padding(
                    padding: EdgeInsets.only(
                      right: gap,
                      bottom: 2,
                      top: 2,
                    ),
                    child: GestureDetector(
                      onTap: () => widget.controller.goToIndex(index),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected
                                ? tokens.accent
                                : tokens.divider,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: OrientedFilePreview(
                            path: path,
                            version: widget.controller
                                .imageContentStamp(path),
                            fit: BoxFit.cover,
                            cacheWidth: 144,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}

/// Slide-mount thumb: 76×76 sunken square, image contained at ≤60×60.
class _EditFilmstripThumb extends StatefulWidget {
  const _EditFilmstripThumb({
    required this.path,
    required this.version,
    required this.selected,
    required this.dirty,
    required this.onTap,
  });

  final String path;
  final int version;
  final bool selected;
  final bool dirty;
  final VoidCallback onTap;

  @override
  State<_EditFilmstripThumb> createState() => _EditFilmstripThumbState();
}

class _EditFilmstripThumbState extends State<_EditFilmstripThumb> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final hover = _hover;
    final fill = selected
        ? FfTokens.nocturneAccentSoft
        : hover
            ? FfTokens.nocturneHv
            : FfTokens.nocturneSunken;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: SizedBox(
          width: MobilePhotoFilmstrip.editMount,
          height: MobilePhotoFilmstrip.editMount,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: selected
                    ? FfTokens.nocturneAc
                    : const Color(0x0FE8EEF4), // ~.06 white hairline
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Stack(
              children: [
                Center(
                  child: Opacity(
                    opacity: selected || hover ? 1 : 0.6,
                    child: SizedBox(
                      width: 60,
                      height: 60,
                      child: OrientedFilePreview(
                        path: widget.path,
                        version: widget.version,
                        fit: BoxFit.contain,
                        cacheWidth: 120,
                      ),
                    ),
                  ),
                ),
                if (widget.dirty)
                  const Positioned(
                    right: 5,
                    top: 5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: FfTokens.gold,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Color(0xCC101418),
                            blurRadius: 0,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: SizedBox(width: 7, height: 7),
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
