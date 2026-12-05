import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../caption_v2_flag.dart';
import 'mobile_design.dart';

/// Centres a fixed 390×844 phone chrome when previewing on desktop.
///
/// When [captionV2ForceMobilePreview] is on, shows an exit control outside
/// the phone so admins can leave preview without digging through Settings.
class MobilePhoneFrame extends StatelessWidget {
  const MobilePhoneFrame({
    super.key,
    required this.child,
    this.width = kCaptionV2MobilePreviewWidth,
    this.height = kCaptionV2MobilePreviewHeight,
    this.background = MobileDesign.bg,
  });

  final Widget child;
  final double width;
  final double height;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: background,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = width.clamp(0.0, constraints.maxWidth);
          final h = height.clamp(0.0, constraints.maxHeight);
          return Column(
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: captionV2ForceMobilePreview,
                builder: (context, forced, _) {
                  if (!forced) return const SizedBox.shrink();
                  return SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () {
                            captionV2ForceMobilePreview.value = false;
                          },
                          icon: const Icon(
                            PhosphorIconsRegular.desktop,
                            size: 16,
                            color: MobileDesign.text,
                          ),
                          label: const Text(
                            'Exit phone layout',
                            style: TextStyle(
                              fontFamily: MobileDesign.font,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: MobileDesign.text,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: MobileDesign.text,
                            backgroundColor: MobileDesign.panel,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: MobileDesign.line2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: w,
                    height: h,
                    child: ClipRect(child: child),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Lets mouse click-drag drive [PageView] / horizontal scrollables on desktop.
///
/// Also skips [FloScrollBehavior]'s reserved scrollbar gutter — mobile chrome
/// (remote, phone frame) should use the full width for grids.
class MobileDragScrollBehavior extends MaterialScrollBehavior {
  const MobileDragScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}
