import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

/// Opens the system share sheet for session image files (AirDrop on Apple).
///
/// Returns false when the platform is not Apple or [paths] is empty.
Future<bool> shareSessionPhotos(
  BuildContext context,
  List<String> paths, {
  Rect? sharePositionOrigin,
}) async {
  if (kIsWeb || !(Platform.isIOS || Platform.isMacOS)) return false;
  final existing = paths.where((p) => File(p).existsSync()).toList();
  if (existing.isEmpty) return false;

  Rect? origin = sharePositionOrigin;
  if (origin == null && context.mounted) {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      origin = box.localToGlobal(Offset.zero) & box.size;
    }
  }

  await Share.shareXFiles(
    existing.map(XFile.new).toList(growable: false),
    sharePositionOrigin: origin,
  );
  return true;
}

bool get shareSessionPhotosSupported =>
    !kIsWeb && (Platform.isIOS || Platform.isMacOS);
