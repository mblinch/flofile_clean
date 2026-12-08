import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'mobile_design.dart';

/// "Camera connected — import?" prompt, in the same bottom-sheet style as
/// the photo grid's FTP / Share / Delete confirmations. True means import.
Future<bool> showMobileCameraImportSheet(
  BuildContext context, {
  required String cameraName,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x99050708),
    isScrollControlled: true,
    builder: (_) => _CameraImportSheet(cameraName: cameraName),
  );
  return ok == true;
}

class _CameraImportSheet extends StatelessWidget {
  const _CameraImportSheet({required this.cameraName});

  final String cameraName;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              decoration: BoxDecoration(
                color: MobileDesign.chip,
                borderRadius: radius,
                border: Border.all(color: MobileDesign.line2),
              ),
              child: Column(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: MobileDesign.accentSoft,
                      border: Border.all(color: MobileDesign.accentEdge),
                    ),
                    child: const Icon(
                      PhosphorIconsRegular.camera,
                      size: 22,
                      color: MobileDesign.accentBright,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '$cameraName connected',
                    textAlign: TextAlign.center,
                    style: MobileDesign.textStyle(
                      size: 16,
                      weight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Review the locked photos on this camera and choose which to bring into this game.',
                    textAlign: TextAlign.center,
                    style: MobileDesign.textStyle(
                      size: 13,
                      height: 18 / 13,
                      color: MobileDesign.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: Material(
                color: Colors.transparent,
                borderRadius: radius,
                child: InkWell(
                  onTap: () => Navigator.of(context).pop(true),
                  borderRadius: radius,
                  child: Ink(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      gradient: const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0xFF243848),
                          Color(0xFF15242E),
                          Color(0xFF0E181F),
                        ],
                        stops: [0, 0.6, 1],
                      ),
                      border: Border.all(color: const Color(0xF24A7A96)),
                      boxShadow: const [
                        BoxShadow(color: Color(0x404A7A96), blurRadius: 18),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        'Review photos',
                        style: MobileDesign.textStyle(
                          size: 16,
                          weight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: Material(
                color: MobileDesign.chip,
                borderRadius: radius,
                child: InkWell(
                  onTap: () => Navigator.of(context).pop(false),
                  borderRadius: radius,
                  child: Center(
                    child: Text(
                      'Not now',
                      style: MobileDesign.textStyle(
                        size: 16,
                        weight: FontWeight.w600,
                        color: MobileDesign.textSecondary,
                      ),
                    ),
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
