import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../flo_layout_constants.dart';
import '../theme/ff_tokens.dart';

/// App-wide toasts shown in the title bar, in the same slot as the
/// "Shortcut hint" pill, instead of Material snackbars at the bottom.
///
/// A header marks that slot with [TopToastSlot]; the toast is drawn there
/// (above routes and dialog barriers, so it stays visible and clickable).
/// Without a mounted slot it drops in just under the title bar instead.
///
/// Call sites keep building a [SnackBar] and call
/// `ScaffoldMessenger.of(context).showTopSnackBar(...)`; its content, action,
/// duration and background colour carry over. The newest toast replaces any
/// toast already showing.
extension TopToastMessenger on ScaffoldMessengerState {
  /// Shows [snackBar] as a top toast (falls back to a real snackbar when no
  /// [TopToastHost] is mounted).
  void showTopSnackBar(SnackBar snackBar) {
    final host = _TopToastHostState._instance;
    if (host == null || !host.mounted) {
      showSnackBar(snackBar);
      return;
    }
    host._show(snackBar);
  }

  /// Hides the current top toast (and any real snackbar).
  void hideTopSnackBar() {
    _TopToastHostState._instance?._hide();
    hideCurrentSnackBar();
  }
}

/// Shows a short text toast without a [BuildContext] (e.g. from a
/// controller). Does nothing when no [TopToastHost] is mounted.
void showTopToastMessage(
  String message, {
  Duration duration = const Duration(seconds: 2),
}) {
  final host = _TopToastHostState._instance;
  if (host == null || !host.mounted) return;
  host._show(SnackBar(content: Text(message), duration: duration));
}

/// Hosts the top toast layer. Mount once, above the app's navigator
/// (in `MaterialApp.builder`).
class TopToastHost extends StatefulWidget {
  const TopToastHost({super.key, required this.child});

  final Widget child;

  @override
  State<TopToastHost> createState() => _TopToastHostState();
}

/// Marks where in a header toasts appear (the shortcut-hint area). Fills its
/// parent; draws nothing itself.
class TopToastSlot extends StatefulWidget {
  const TopToastSlot({super.key, this.alignment = Alignment.center});

  /// Where in the slot the toast sits (e.g. [Alignment.centerLeft] when it
  /// shares the header with a hint on its left).
  final Alignment alignment;

  /// True while a toast is showing in a header slot, so the header can hide
  /// its own tip underneath.
  static final ValueNotifier<bool> showing = ValueNotifier<bool>(false);

  /// True while the header's own tip pill is showing in the title bar, so
  /// anything else floating there (the update pill) can step aside.
  static final ValueNotifier<bool> tipShowing = ValueNotifier<bool>(false);

  @override
  State<TopToastSlot> createState() => _TopToastSlotState();
}

class _TopToastSlotState extends State<TopToastSlot> {
  static final List<_TopToastSlotState> _mounted = [];

  final LayerLink link = LayerLink();
  Size size = Size.zero;

  /// The most recently mounted slot wins (the top route's header).
  static _TopToastSlotState? get current =>
      _mounted.isEmpty ? null : _mounted.last;

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
    _TopToastHostState._instance?._slotsChanged();
  }

  @override
  void didUpdateWidget(covariant TopToastSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.alignment != widget.alignment) {
      _TopToastHostState._instance?._slotsChanged();
    }
  }

  @override
  void dispose() {
    _mounted.remove(this);
    _TopToastHostState._instance?._slotsChanged();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        size = constraints.biggest;
        return CompositedTransformTarget(
          link: link,
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

class _TopToastHostState extends State<TopToastHost> {
  static _TopToastHostState? _instance;

  SnackBar? _bar;
  int _id = 0;
  bool _visible = false;
  bool _hovering = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _instance = this;
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (identical(_instance, this)) _instance = null;
    super.dispose();
  }

  void _slotsChanged() {
    // Slots mount/unmount during build; repaint after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {});
      _syncShowing();
    });
  }

  void _syncShowing() {
    final inSlot = _visible && _bar != null && _TopToastSlotState.current != null;
    if (TopToastSlot.showing.value != inSlot) {
      TopToastSlot.showing.value = inSlot;
    }
  }

  void _show(SnackBar bar) {
    _timer?.cancel();
    setState(() {
      _bar = bar;
      _id++;
      _visible = true;
    });
    _syncShowing();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    final bar = _bar;
    if (bar == null || !_visible) return;
    _timer = Timer(bar.duration, () {
      if (!mounted) return;
      if (_hovering) return; // re-armed on hover exit
      _hide();
    });
  }

  void _hide() {
    _timer?.cancel();
    if (!mounted || !_visible) return;
    setState(() => _visible = false);
    _syncShowing();
  }

  Widget _animated(SnackBar bar, {required bool inHeader}) {
    return IgnorePointer(
      ignoring: !_visible,
      child: AnimatedSlide(
        offset: _visible ? Offset.zero : Offset(0, inHeader ? -0.35 : -0.5),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: _visible ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          onEnd: () {
            if (!_visible && mounted) setState(() => _bar = null);
          },
          child: MouseRegion(
            onEnter: (_) {
              _hovering = true;
              _timer?.cancel();
            },
            onExit: (_) {
              _hovering = false;
              _startTimer();
            },
            child: _TopToast(
              key: ValueKey(_id),
              bar: bar,
              compact: inHeader,
              onDismiss: _hide,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bar = _bar;
    final slot = _TopToastSlotState.current;
    final Widget? toast;
    if (bar == null) {
      toast = null;
    } else if (slot != null) {
      // In the header's hint slot, centred, never wider than the slot.
      final maxWidth = (slot.size.width - 16).clamp(120.0, 620.0);
      final align = slot.widget.alignment;
      toast = Positioned(
        left: 0,
        top: 0,
        child: CompositedTransformFollower(
          link: slot.link,
          showWhenUnlinked: false,
          targetAnchor: align,
          followerAnchor: align,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: _animated(bar, inHeader: true),
          ),
        ),
      );
    } else {
      final mq = MediaQuery.maybeOf(context);
      final top = (mq?.viewPadding.top ?? 0) + kFloUnifiedTitleBarHeight + 8;
      toast = Positioned(
        top: top,
        left: 16,
        right: 16,
        child: Align(
          alignment: Alignment.topCenter,
          child: _animated(bar, inHeader: false),
        ),
      );
    }
    return Stack(
      children: [
        widget.child,
        if (toast != null) toast,
      ],
    );
  }
}

enum _Tone { info, success, warn, error }

class _TopToast extends StatelessWidget {
  const _TopToast({
    super.key,
    required this.bar,
    required this.onDismiss,
    this.compact = false,
  });

  final SnackBar bar;

  /// Single-line pill sized to sit in the title bar.
  final bool compact;
  final VoidCallback onDismiss;

  /// Reads the call site's background colour (red for errors, green for
  /// success, …) as a tone; the toast itself always stays dark.
  _Tone get _tone {
    final bg = bar.backgroundColor;
    if (bg == null) return _Tone.info;
    final hsv = HSVColor.fromColor(bg);
    if (hsv.saturation < 0.25) return _Tone.info;
    final h = hsv.hue;
    if (h < 18 || h >= 330) return _Tone.error;
    if (h < 55) return _Tone.warn;
    if (h >= 75 && h < 170) return _Tone.success;
    return _Tone.info;
  }

  @override
  Widget build(BuildContext context) {
    final tone = _tone;
    final ink = switch (tone) {
      _Tone.info => FfTokens.focus,
      _Tone.success => FfTokens.sessionOk,
      _Tone.warn => FfTokens.sessionWarn,
      _Tone.error => FfTokens.danger,
    };
    final fill = switch (tone) {
      _Tone.info => FfTokens.nocturneAccentSoft,
      _Tone.success => ffAdapt(const Color(0xFF17271F)),
      _Tone.warn => ffAdapt(const Color(0xFF2A2716)),
      _Tone.error => ffAdapt(const Color(0xFF2E1B1B)),
    };
    final edge = switch (tone) {
      _Tone.info => FfTokens.nocturneAccentEdge,
      _Tone.success => ffAdapt(const Color(0x4D7FD6A0)),
      _Tone.warn => FfTokens.sessionWarnRing,
      _Tone.error => ffAdapt(const Color(0x66F07167)),
    };
    final icon = switch (tone) {
      _Tone.info => PhosphorIconsFill.info,
      _Tone.success => PhosphorIconsFill.checkCircle,
      _Tone.warn => PhosphorIconsFill.warning,
      _Tone.error => PhosphorIconsFill.warningCircle,
    };
    final textStyle = TextStyle(
      fontFamily: FfTokens.fontFamily,
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      height: 1.3,
      color: FfTokens.nocturneTx,
      decoration: TextDecoration.none,
    );
    final action = bar.action;
    // Plain text messages get the tone icon; custom content brings its own.
    final showIcon = bar.content is Text;

    return ConstrainedBox(
      constraints: compact
          ? const BoxConstraints(maxWidth: 620, minHeight: 28, maxHeight: 28)
          : const BoxConstraints(maxWidth: 620, minHeight: 32),
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onDismiss,
          child: Container(
            padding: EdgeInsets.fromLTRB(
              showIcon ? (compact ? 5 : 7) : 14,
              compact ? 0 : 5,
              action != null ? 4 : 14,
              compact ? 0 : 5,
            ),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(compact ? 999 : 16),
              border: Border.all(color: edge),
              boxShadow: [
                BoxShadow(
                  color: ffAdapt(const Color(0x73000000)),
                  blurRadius: 16,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: IconTheme.merge(
              data: IconThemeData(color: FfTokens.nocturneTx, size: 16),
              child: DefaultTextStyle(
                style: textStyle,
                maxLines: compact ? 1 : 3,
                overflow: TextOverflow.ellipsis,
                child: TextButtonTheme(
                  data: TextButtonThemeData(
                    style: TextButton.styleFrom(
                      foregroundColor: ink,
                      visualDensity: VisualDensity.compact,
                      textStyle: textStyle.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showIcon) ...[
                        Container(
                          width: 20,
                          height: 20,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: tone == _Tone.info
                                ? FfTokens.nocturneAccentDeep
                                : ink.withValues(alpha: 0.16),
                            shape: BoxShape.circle,
                          ),
                          child: PhosphorIcon(icon, size: 12, color: ink),
                        ),
                        const SizedBox(width: 9),
                      ],
                      Flexible(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: compact ? 0 : 2,
                          ),
                          child: bar.content,
                        ),
                      ),
                      if (action != null) ...[
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: () {
                            onDismiss();
                            action.onPressed();
                          },
                          child: Text(action.label),
                        ),
                      ],
                    ],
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
