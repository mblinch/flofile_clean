import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../caption_style/verb_label_from_caption.dart';
import '../utils/exiftool_helper.dart';
import 'flo_caption_mark.dart';
import 'verb_classifier_channel.dart';

/// Shares training data for the verb models from chosen photographers.
///
/// When a contributor's photo is sent by FTP, FloFile reads the verb back out
/// of its caption and uploads only Vision's feature print of the photo (768
/// numbers) with that verb. The photo, the caption and the player names stay
/// on the Mac.
///
/// Contributors are picked by the admin: a document
/// `trainingContributors/<email, lower case>` in Firestore. Removing it stops
/// sharing. A contributor can also turn sharing off in Preferences.
///
/// Left out: AI-written captions not checked yet, captions with no verb, and
/// anything that fails; sharing never gets in the way of sending.
class TrainingPrintService {
  TrainingPrintService._();
  static final TrainingPrintService instance = TrainingPrintService._();

  static const collection = 'trainingPrints';
  static const contributors = 'trainingContributors';
  static const _keyEnabled = 'training_prints_enabled';
  static const _keyNoticeShown = 'training_prints_notice_shown';

  /// Shown once, the first time a contributor's photo is shared.
  static const notice = 'Sharing feature prints (numbers only, no photos) of '
      'sent photos to improve verb suggestions. Turn off in Preferences.';

  String? _checkedUid;
  bool _contributor = false;
  Future<void> _queue = Future.value();

  @visibleForTesting
  static FirebaseFirestore Function() firestore =
      () => FirebaseFirestore.instance;

  /// Whether the signed-in user is a chosen contributor (checked once per
  /// sign-in).
  Future<bool> isContributor() async {
    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email?.trim().toLowerCase() ?? '';
    if (user == null || email.isEmpty) return false;
    if (_checkedUid == user.uid) return _contributor;
    try {
      final doc = await firestore().collection(contributors).doc(email).get();
      _contributor = doc.exists;
    } catch (e) {
      debugPrint('TrainingPrintService: contributor check failed: $e');
      return false;
    }
    _checkedUid = user.uid;
    return _contributor;
  }

  Future<bool> sharingEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_keyEnabled) ?? true;

  Future<void> setSharingEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_keyEnabled, value);

  /// Called after [path] was sent. Queued so a big send doesn't run many
  /// reads at once. Completes with [notice] the first time something is
  /// shared, else null.
  Future<String?> onSent({required String path, required String sport}) {
    final done = Completer<String?>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await _share(path, sport.trim().toLowerCase()));
      } catch (e) {
        debugPrint('TrainingPrintService: $e');
        done.complete(null);
      }
    });
    return done.future;
  }

  Future<String?> _share(String path, String sport) async {
    if (!VerbClassifierChannel.supported || sport.isEmpty) return null;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    if (!await sharingEnabled() || !await isContributor()) return null;

    final file = await _readCaption(path);
    if (file == null || file.review == FloCaptionMark.reviewAi) return null;
    final label = VerbCaptionLabeler(sport)
        .label(file.caption, checkSport: false)
        .label;
    if (label == null) return null;

    final print = await VerbClassifierChannel.featurePrint(path);
    if (print == null) return null;

    final id = sha1
        .convert(utf8.encode('${user.uid}|${p.basename(path).toLowerCase()}'
            '|$sport'))
        .toString();
    String appVersion = '';
    try {
      appVersion = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    try {
      await firestore().collection(collection).doc(id).set({
        'uid': user.uid,
        'sport': sport,
        'verb': label.verb,
        'revision': print.revision,
        'dims': print.values.length,
        'print': Blob(print.values.buffer.asUint8List(
          print.values.offsetInBytes,
          print.values.lengthInBytes,
        )),
        'appVersion': appVersion,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      // A photo sent again is already shared: the rules allow no overwrite.
      if (e.code == 'permission-denied') return null;
      rethrow;
    }

    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_keyNoticeShown) ?? false) return null;
    await prefs.setBool(_keyNoticeShown, true);
    return notice;
  }

  Future<({String caption, String review})?> _readCaption(String path) async {
    final proc = await ExiftoolHelper.run([
      '-config',
      await FloCaptionMark.configPath(),
      '-j',
      '-charset',
      'iptc=UTF8',
      '-XMP-dc:Description',
      '-IPTC:Caption-Abstract',
      '-${FloCaptionMark.reviewTag}',
      path,
    ]);
    if (!proc.isSuccess || proc.stdoutText.trim().isEmpty) return null;
    final rows = jsonDecode(proc.stdoutText);
    if (rows is! List || rows.isEmpty || rows.first is! Map) return null;
    final row = rows.first as Map;
    return (
      caption: (row['Description'] ?? row['Caption-Abstract'] ?? '').toString(),
      review: row['CaptionReview']?.toString().trim() ?? '',
    );
  }

  /// Admin: writes every shared print to `<sport>.jsonl` files in
  /// [folder] for tool/train_verb_prints.swift. One JSON object per line:
  /// sport, verb, revision, dims, uid and the print as base64 float32.
  /// Returns a one-line summary.
  Future<String> downloadPrints(String folder) async {
    final dir = Directory(folder);
    await dir.create(recursive: true);
    final lines = <String, StringBuffer>{};
    var total = 0;
    DocumentSnapshot<Map<String, dynamic>>? last;
    while (true) {
      Query<Map<String, dynamic>> query = firestore()
          .collection(collection)
          .orderBy(FieldPath.documentId)
          .limit(500);
      if (last != null) query = query.startAfterDocument(last);
      final page = await query.get();
      for (final doc in page.docs) {
        final d = doc.data();
        final print = d['print'];
        final sport = d['sport'];
        if (print is! Blob || sport is! String) continue;
        lines.putIfAbsent(sport, StringBuffer.new).writeln(jsonEncode({
          'sport': sport,
          'verb': d['verb'],
          'revision': d['revision'],
          'dims': d['dims'],
          'uid': d['uid'],
          'print': base64Encode(print.bytes),
        }));
        total++;
      }
      if (page.docs.length < 500) break;
      last = page.docs.last;
    }
    final counts = <String>[];
    for (final entry in lines.entries) {
      await File(p.join(folder, '${entry.key}.jsonl'))
          .writeAsString(entry.value.toString());
      final n = '\n'.allMatches(entry.value.toString()).length;
      counts.add('${entry.key} $n');
    }
    if (total == 0) return 'No shared prints yet.';
    return 'Downloaded $total shared prints (${counts.join(', ')}).';
  }
}
