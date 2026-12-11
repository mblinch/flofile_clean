import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import '../../../theme/ff_backdrop.dart';
import 'mobile_design.dart';
import 'mobile_glass.dart';

/// One camera brand's USB setup for importing to an iPhone.
class _BrandGuide {
  const _BrandGuide(this.brand, this.models, this.steps);

  final String brand;
  final String models;
  final List<String> steps;
}

const _guides = [
  _BrandGuide('Sony', 'α1 II, α9 III, α7 / α7R / α7S', [
    'Use MTP mode. The quickest way: plug the camera in, and when it pops up asking how to connect, choose MTP.',
    'To skip that pop-up every time, set it once in the menu: MENU → Setup → USB → USB Connection Mode → MTP.',
    'Make sure PC Remote is off (MENU → Network → PC Remote Function). In PC Remote mode the camera connects but shares no photos.',
    'Flo File imports JPEGs, so set File Format to JPEG or RAW+J, not RAW or HEIF only.',
    'Flo File then finds the camera on its own and offers to import.',
    'If the camera says "Check connected device", turn USB Power Supply off on the same menu page, and make sure the cable is a USB-C data cable.',
  ]),
  _BrandGuide('Canon', 'EOS R1, R3, R5, R6, R8', [
    'Nothing to set: EOS cameras connect over USB on their own.',
    'Turn Wi-Fi and Bluetooth off in the camera\'s wireless settings. EOS bodies won\'t talk over USB while a wireless connection is on.',
    'Plug in, then switch the camera on if Flo File doesn\'t find it.',
  ]),
  _BrandGuide('Nikon', 'Z9, Z8, Z6III, Zf, D6', [
    'Usually nothing to set: Nikon connects as MTP/PTP by default.',
    'If your body has Setup menu → USB, choose MTP/PTP.',
    'If the camera isn\'t found, end any SnapBridge, Wi-Fi or Bluetooth connection first.',
  ]),
  _BrandGuide('Fujifilm', 'X-H2S, X-H2, X-T5, GFX', [
    'Set Up → Connection Setting → PC Connection Mode (USB Setting on some models).',
    'Choose USB Card Reader.',
    'Turn the camera off and on again after changing the setting, then plug in.',
  ]),
  _BrandGuide('Panasonic Lumix', 'S1R II, S5 II, GH7, G9 II', [
    'Setup → IN/OUT → USB Mode.',
    'Choose PC(Storage). The camera shows up as a drive: tap Import, then pick it under Locations in Files and tap Open.',
  ]),
  _BrandGuide('Card reader', 'SD, CFexpress, XQD', [
    'Plug the reader into the phone with the card in it.',
    'Tap Import. In Files, tap Locations, select the reader, then tap Open on the card folder.',
    'Flo File remembers the reader, so next time it usually skips Files.',
  ]),
];

const _tips = [
  'Use a USB-C data cable. Some short or charge-only cables carry power but no data.',
  'Unlock your iPhone before plugging in, and tap Allow if it asks to let an accessory connect.',
  'Close the Photos app if it is open on its Import screen; only one app can use the camera.',
];

/// Full-screen "Camera setup guide" page wrapping [MobileCameraUsbGuide].
class MobileCameraUsbGuidePage extends StatelessWidget {
  const MobileCameraUsbGuidePage({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const MobileCameraUsbGuidePage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        PhosphorIconsRegular.caretLeft,
                        color: MobileDesign.text,
                        size: 22,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        'Camera setup guide',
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
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    12,
                    20,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: const [MobileCameraUsbGuide()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Connecting your camera" help, one expandable row per brand.
class MobileCameraUsbGuide extends StatefulWidget {
  const MobileCameraUsbGuide({super.key});

  @override
  State<MobileCameraUsbGuide> createState() => _MobileCameraUsbGuideState();
}

class _MobileCameraUsbGuideState extends State<MobileCameraUsbGuide> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'CONNECTING YOUR CAMERA',
          style: MobileDesign.textStyle(
            size: 11,
            weight: FontWeight.w700,
            color: MobileDesign.textMuted,
          ),
        ),
        const SizedBox(height: 8),
        MobileGlassCard(
          radius: 16,
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < _guides.length; i++) ...[
                if (i > 0)
                  const Divider(
                      height: 1, thickness: 1, color: MobileDesign.line),
                _brandRow(_guides[i]),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        MobileGlassCard(
          radius: 16,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Column(
            children: [
              for (final tip in _tips) _bullet(tip, MobileDesign.textSecondary),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Menu names can differ by model and firmware.',
          style: MobileDesign.textStyle(
            size: 11.5,
            weight: FontWeight.w500,
            color: MobileDesign.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _brandRow(_BrandGuide guide) {
    final open = _open == guide.brand;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _open = open ? null : guide.brand),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          guide.brand,
                          style: MobileDesign.textStyle(
                            size: 15,
                            weight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          guide.models,
                          style: MobileDesign.textStyle(
                            size: 12,
                            weight: FontWeight.w500,
                            color: MobileDesign.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    open
                        ? PhosphorIconsRegular.caretUp
                        : PhosphorIconsRegular.caretDown,
                    size: 16,
                    color: MobileDesign.textSecondary,
                  ),
                ],
              ),
              if (open) ...[
                const SizedBox(height: 10),
                for (var i = 0; i < guide.steps.length; i++)
                  _step(i + 1, guide.steps[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _step(int number, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: MobileDesign.accent.withValues(alpha: 0.22),
              border: Border.all(
                color: MobileDesign.accentBright.withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              '$number',
              style: MobileDesign.textStyle(
                size: 11,
                weight: FontWeight.w700,
                color: MobileDesign.accentBright,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: MobileDesign.textStyle(
                size: 13.5,
                weight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bullet(String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: 8),
            child: Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: MobileDesign.textStyle(
                size: 12.5,
                weight: FontWeight.w500,
                color: color,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
