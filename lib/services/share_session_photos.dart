import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../photo_edit/photo_edit_session.dart';

/// Opens the system share sheet for session image files (AirDrop on Apple).
///
/// Returns false when the platform is not Apple or [paths] is empty.
///
/// When [editSession] is set, any unsaved crop/grade drafts are baked onto
/// disk first so AirDrop sends the edited pixels — not the original frame.
Future<bool> shareSessionPhotos(
  BuildContext context,
  List<String> paths, {
  Rect? sharePositionOrigin,
  PhotoEditSession? editSession,
}) async {
  if (kIsWeb || !(Platform.isIOS || Platform.isMacOS)) return false;
  final existing = paths.where((p) => File(p).existsSync()).toList();
  if (existing.isEmpty) return false;

  if (editSession != null) {
    for (final path in existing) {
      if (!editSession.isDirty(path)) continue;
      await editSession.apply(path);
      if (editSession.error != null) return false;
    }
  }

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
