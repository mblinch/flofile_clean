import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../services/card_ingest_service.dart';
import '../../../utils/camera_ingest_bridge.dart';
import 'mobile_camera_usb_guide.dart';
import 'mobile_design.dart';
import 'mobile_glass.dart';

/// Opens the camera setup guide in its own page. Show it only while no
/// camera is connected.
class CameraSetupGuideRow extends StatelessWidget {
  const CameraSetupGuideRow({super.key});

  @override
  Widget build(BuildContext context) {
    return MobileGlassTile(
      radius: 14,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => MobileCameraUsbGuidePage.open(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              children: [
                const Icon(
                  PhosphorIconsRegular.camera,
                  size: 20,
                  color: MobileDesign.accentBright,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Camera setup guide',
                        style: MobileDesign.textStyle(
                          size: 15,
                          weight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Camera not showing up? USB settings for Sony, Canon, Nikon and more.',
                        style: MobileDesign.textStyle(
                          size: 12,
                          weight: FontWeight.w500,
                          color: MobileDesign.textMuted,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 16,
                  color: MobileDesign.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Centered result when nothing was copied: what happened, whether the
/// camera is still plugged in, and the way to declined photos.
class CardIngestResultCard extends StatelessWidget {
  const CardIngestResultCard({
    super.key,
    required this.result,
    required this.summary,
    required this.cameraSource,
    required this.onSeeDeclined,
  });

  final CardIngestResult result;
  final String summary;

  /// Camera the import read from, or null for a card / card reader.
  final String? cameraSource;
  final VoidCallback? onSeeDeclined;

  @override
  Widget build(BuildContext context) {
    final IconData icon;
    final Color tint;
    final String title;
    if (result.error != null) {
      icon = PhosphorIconsRegular.warningCircle;
      tint = MobileDesign.danger;
      title = 'Couldn\'t import';
    } else if (result.matched == 0) {
      icon = PhosphorIconsRegular.lockSimple;
      tint = MobileDesign.textSecondary;
      title = 'No locked photos';
    } else {
      icon = PhosphorIconsRegular.checkCircle;
      tint = MobileDesign.ok;
      title = 'All caught up';
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: MobileGlassCard(
          radius: 22,
          rimColor: result.error != null
              ? MobileDesign.danger.withValues(alpha: 0.55)
              : null,
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: double.infinity),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tint.withValues(alpha: 0.14),
                  border: Border.all(color: tint.withValues(alpha: 0.5)),
                  boxShadow: [
                    BoxShadow(
                      color: tint.withValues(alpha: 0.2),
                      blurRadius: 20,
                    ),
                  ],
                ),
                child: Icon(icon, size: 32, color: tint),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style:
                    MobileDesign.textStyle(size: 20, weight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                summary,
                textAlign: TextAlign.center,
                style: MobileDesign.textStyle(
                  size: 14,
                  weight: FontWeight.w500,
                  color: MobileDesign.textSecondary,
                  height: 1.4,
                ),
              ),
              ValueListenableBuilder<ConnectedCamera?>(
                valueListenable: CameraIngestBridge.connected,
                builder: (context, camera, _) {
                  if (camera == null && cameraSource == null) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: CameraStatusPill(
                      name: camera?.name ?? cameraSource!,
                      connected: camera != null,
                    ),
                  );
                },
              ),
              if (onSeeDeclined != null) ...[
                const SizedBox(height: 20),
                const Divider(height: 1, color: MobileDesign.line),
                const SizedBox(height: 6),
                TextButton.icon(
                  onPressed: onSeeDeclined,
                  icon: const Icon(
                    PhosphorIconsRegular.eye,
                    size: 16,
                    color: MobileDesign.accentBright,
                  ),
                  label: Text(
                    'See declined photos (${result.declined})',
                    style: MobileDesign.textStyle(
                      size: 14,
                      weight: FontWeight.w600,
                      color: MobileDesign.accentBright,
                    ),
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

/// "ILCE-1M2 connected" with a softly pulsing green dot, or a grey
/// "disconnected" once the camera is unplugged.
class CameraStatusPill extends StatefulWidget {
  const CameraStatusPill({
    super.key,
    required this.name,
    required this.connected,
    this.text,
  });

  final String name;
  final bool connected;

  /// Replaces the "<name> connected / disconnected" text.
  final String? text;

  @override
  State<CameraStatusPill> createState() => _CameraStatusPillState();
}

class _CameraStatusPillState extends State<CameraStatusPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.connected) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(CameraStatusPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connected && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.connected) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.connected;
    final dot = connected ? MobileDesign.ok : MobileDesign.textMuted;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
      decoration: BoxDecoration(
        color: connected
            ? MobileDesign.ok.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: connected
              ? MobileDesign.ok.withValues(alpha: 0.35)
              : MobileDesign.line2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            PhosphorIconsRegular.camera,
            size: 15,
            color: connected ? MobileDesign.text : MobileDesign.textMuted,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              widget.text ??
                  (connected
                      ? '${widget.name} connected'
                      : '${widget.name} disconnected'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MobileDesign.textStyle(
                size: 12.5,
                weight: FontWeight.w600,
                color: connected ? MobileDesign.text : MobileDesign.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          AnimatedBuilder(
            animation: _pulse,
            builder: (context, _) {
              final t = connected ? _pulse.value : 0.0;
              return Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: dot,
                  boxShadow: connected
                      ? [
                          BoxShadow(
                            color: dot.withValues(alpha: 0.25 + 0.35 * t),
                            blurRadius: 4 + 6 * t,
                            spreadRadius: 1 + 2 * t,
                          ),
                        ]
                      : null,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
