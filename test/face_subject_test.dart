import 'dart:typed_data';

import 'package:quick_cap/services/face_id/face_id_channel.dart';
import 'package:quick_cap/services/face_id/face_roster_session.dart';
import 'package:quick_cap/services/mlb_api_service.dart' show Player;
import 'package:flutter_test/flutter_test.dart';

FaceMatch _match(
  String name, {
  required double x,
  required double width,
  double y = 0.5,
  double? quality,
  double margin = 0.2,
}) =>
    FaceMatch(
      face: FaceEmbedding(
        vector: Float32List(4),
        x: x,
        y: y,
        width: width,
        height: width,
        quality: quality,
      ),
      entry: FaceRosterEntry(
        player: Player(fullName: name, firstName: name, displayName: name),
        isHome: true,
      ),
      score: 0.5,
      margin: margin,
    );

void main() {
  test('no faces gives no subject', () {
    expect(pickSubjectFace(const []), isNull);
  });

  test('a sharp centred face beats a bigger blurry one at the edge', () {
    // Anthem line-up: near player large but soft at the left edge,
    // captioned player sharp in the middle.
    final nearBlurry = _match('Near', x: 0.02, width: 0.2, quality: 0.1);
    final subject = _match('Subject', x: 0.5, width: 0.08, quality: 0.6);
    expect(pickSubjectFace([nearBlurry, subject])!.entry.player.fullName,
        'Subject');
  });

  test('with equal sharpness the bigger, more central face wins', () {
    final small = _match('Small', x: 0.85, width: 0.04, quality: 0.4);
    final big = _match('Big', x: 0.42, width: 0.12, quality: 0.4);
    expect(pickSubjectFace([small, big])!.entry.player.fullName, 'Big');
  });

  test('the recognition margin does not decide the subject', () {
    final sureButSoft =
        _match('Sure', x: 0.1, width: 0.05, quality: 0.1, margin: 0.4);
    final sharp = _match('Sharp', x: 0.45, width: 0.08, quality: 0.7,
        margin: 0.02);
    expect(pickSubjectFace([sureButSoft, sharp])!.entry.player.fullName,
        'Sharp');
  });
}
