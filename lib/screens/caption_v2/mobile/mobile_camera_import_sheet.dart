import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'mobile_glass.dart';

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
    barrierColor: MobileGlass.barrier,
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
    return MobileGlassActionSheet(
      icon: PhosphorIconsRegular.camera,
      title: '$cameraName connected',
      message:
          'Review the locked photos on this camera and choose which to bring into this game.',
      actions: [
        MobileSheetButton(
          label: 'Review photos',
          kind: MobileSheetButtonKind.primary,
          onTap: () => Navigator.of(context).pop(true),
        ),
        MobileSheetButton(
          label: 'Not now',
          muted: true,
          onTap: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}
