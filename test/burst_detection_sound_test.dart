import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/services/burst_detection_sound.dart';

void main() {
  test('bundled marimba chime is a playable wav', () {
    final file = File(BurstDetectionSound.assetPath);
    expect(file.existsSync(), isTrue);
    final wav = file.readAsBytesSync();
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    final data = ByteData.sublistView(Uint8List.fromList(wav));
    final sampleRate = data.getUint32(24, Endian.little);
    final dataBytes = data.getUint32(40, Endian.little);
    expect(sampleRate, 48000);
    expect(dataBytes, wav.length - 44);
    expect(dataBytes / sampleRate / 2, closeTo(0.5, 0.05));
  });
}
