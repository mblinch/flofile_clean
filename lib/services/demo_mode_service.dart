import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'flofile_storage_service.dart';
import 'ftpclient_service.dart';
import 'preferences_service.dart';

/// Reviewer / first-run demo: sample photos in a ready-made game plus a
/// simulated FTP server, so every main flow works without an account, a
/// camera or a real newsroom server (App Review Guideline 2.1).
///
/// Uploads to [kDemoFtpHost] never touch the network; see
/// [FtpClientService.uploadFile].
class DemoModeService {
  DemoModeService._();
  static final DemoModeService instance = DemoModeService._();

  static const String ftpProfileName = 'FloFile Demo Server';
  static const String sport = 'baseball';
  static const String homeTeam = 'Toronto Blue Jays';
  static const String awayTeam = 'Boston Red Sox';
  static const int photoCount = 8;

  /// Sets everything up; safe to call again (existing photos are kept).
  /// Returns the demo game folder path.
  Future<String> enable() async {
    final prefs = await PreferencesService.getInstance();

    final folder = await FloFileStorage.ensureGameFolder(
      date: DateTime.now(),
      homeTeam: homeTeam,
      awayTeam: awayTeam,
    );
    await _writeSamplePhotos(folder);

    if ((await prefs.getPhotographerName()).trim().isEmpty) {
      await prefs.savePhotographerName('Demo Photographer');
    }
    if ((await prefs.getRenameInitials()).trim().isEmpty) {
      await prefs.saveRenameInitials('DP');
    }

    await prefs.saveCurrentSport(sport);
    await prefs.saveStartupLastTeams(
      sport: sport,
      homeTeam: homeTeam,
      awayTeam: awayTeam,
    );

    final profiles = await prefs.getFtpProfiles();
    profiles[ftpProfileName] = {
      'host': kDemoFtpHost,
      'username': 'reviewer',
      'password': 'demo',
      'port': '21',
      'remotePath': '/photos',
      'passiveMode': true,
      'tls': FtpTls.off.storageValue,
    };
    await prefs.saveFtpProfiles(profiles);
    await prefs.saveCurrentFtpProfile(ftpProfileName);
    await prefs.saveFtpModeEnabled(true);

    return folder;
  }

  Future<void> _writeSamplePhotos(String folder) async {
    final missing = <int>[
      for (var i = 1; i <= photoCount; i++)
        if (!File(p.join(folder, _fileName(i))).existsSync()) i,
    ];
    if (missing.isEmpty) return;
    final encoded = await Isolate.run(
      () => [for (final i in missing) _renderSample(i)],
    );
    for (var k = 0; k < missing.length; k++) {
      await File(p.join(folder, _fileName(missing[k])))
          .writeAsBytes(encoded[k], flush: true);
    }
    debugPrint('[Demo] wrote ${missing.length} sample photos to $folder');
  }

  static String _fileName(int i) =>
      'FLO_DEMO_${i.toString().padLeft(4, '0')}.jpg';
}

/// A simple ballpark scene: sky, outfield, infield dirt and two players.
/// Drawn on the fly so the app ships no stock photography.
Uint8List _renderSample(int index) {
  const w = 1800;
  const h = 1200;
  final image = img.Image(width: w, height: h);

  // Sky, darkening toward the top.
  for (var y = 0; y < h ~/ 2; y += 20) {
    final t = y / (h / 2);
    img.fillRect(
      image,
      x1: 0,
      y1: y,
      x2: w,
      y2: y + 20,
      color: img.ColorRgb8(
        (40 + 70 * t).round(),
        (90 + 90 * t).round(),
        (170 + 60 * t).round(),
      ),
    );
  }
  // Outfield grass with mowing stripes.
  for (var x = 0; x < w; x += 150) {
    final light = (x ~/ 150).isEven;
    img.fillRect(
      image,
      x1: x,
      y1: h ~/ 2,
      x2: x + 150,
      y2: h,
      color: light ? img.ColorRgb8(46, 139, 62) : img.ColorRgb8(38, 120, 52),
    );
  }
  // Infield dirt.
  img.fillCircle(
    image,
    x: w ~/ 2,
    y: h + 260,
    radius: 620,
    color: img.ColorRgb8(176, 122, 74),
  );

  // Two players; the batter's team alternates between frames.
  final blue = img.ColorRgb8(19, 74, 142);
  final grey = img.ColorRgb8(150, 150, 158);
  final shift = (index * 97) % 420;
  _player(image, x: 520 + shift, y: 640, jersey: index.isEven ? blue : grey);
  _player(image,
      x: 1180 - shift ~/ 2, y: 700, jersey: index.isEven ? grey : blue);
  // The ball.
  img.fillCircle(
    image,
    x: 860 + shift,
    y: 420 + (index * 37) % 160,
    radius: 14,
    color: img.ColorRgb8(250, 250, 245),
    antialias: true,
  );

  // Label so nobody mistakes this for a real news photo.
  img.fillRect(
    image,
    x1: 40,
    y1: 40,
    x2: 900,
    y2: 150,
    color: img.ColorRgba8(0, 0, 0, 150),
    radius: 14,
  );
  img.drawString(
    image,
    'FloFile demo photo $index of ${DemoModeService.photoCount}',
    font: img.arial48,
    x: 70,
    y: 70,
    color: img.ColorRgb8(255, 255, 255),
  );

  return img.encodeJpg(image, quality: 86);
}

void _player(
  img.Image image, {
  required int x,
  required int y,
  required img.Color jersey,
}) {
  final skin = img.ColorRgb8(214, 170, 130);
  final pants = img.ColorRgb8(235, 235, 230);
  // Legs, body, head, cap.
  img.fillRect(image,
      x1: x - 45, y1: y + 170, x2: x - 8, y2: y + 330, color: pants);
  img.fillRect(image,
      x1: x + 8, y1: y + 170, x2: x + 45, y2: y + 330, color: pants);
  img.fillRect(image,
      x1: x - 60, y1: y, x2: x + 60, y2: y + 180, color: jersey, radius: 22);
  img.fillCircle(image,
      x: x, y: y - 50, radius: 48, color: skin, antialias: true);
  img.fillRect(image,
      x1: x - 50,
      y1: y - 110,
      x2: x + 50,
      y2: y - 70,
      color: jersey,
      radius: 18);
}
