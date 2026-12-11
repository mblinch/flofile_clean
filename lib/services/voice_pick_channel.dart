import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One finished utterance: its text and the voiceprint of who said it.
class VoiceUtterance {
  const VoiceUtterance(this.text, {this.print = const [], this.frames = 0});

  factory VoiceUtterance.from(Object? raw) {
    if (raw is String) return VoiceUtterance(raw);
    if (raw is Map) {
      final p = raw['print'];
      return VoiceUtterance(
        (raw['text'] as String?) ?? '',
        print:
            p is List ? [for (final v in p) (v as num).toDouble()] : const [],
        frames: (raw['frames'] as num?)?.toInt() ?? 0,
      );
    }
    return const VoiceUtterance('');
  }

  final String text;

  /// MFCC means then spreads (see `VoicePrint.swift`); empty if no speech.
  final List<double> print;

  /// Speech frames measured (10 ms each).
  final int frames;
}

/// Live microphone speech-to-text (macOS, Apple Speech). See
/// `macos/Runner/VoicePickPlugin.swift`.
class VoicePickChannel {
  VoicePickChannel._();

  static const _channel = MethodChannel('caption_writer/voice_pick');

  static bool get supported => !kIsWeb && Platform.isMacOS;

  /// The phone's voice bar (iOS has the same speech plugin).
  static bool get supportedOnPhone => !kIsWeb && Platform.isIOS;

  static final StreamController<String> _partials =
      StreamController<String>.broadcast();
  static final StreamController<VoiceUtterance> _ended =
      StreamController<VoiceUtterance>.broadcast();
  static final StreamController<double> _levels =
      StreamController<double>.broadcast();
  static final StreamController<void> _deviceChanges =
      StreamController<void>.broadcast();
  static bool _listening = false;

  /// The Mac's microphone changed while listening (headphones connected or
  /// removed). The mic has been closed; call [start] again to use the new
  /// one.
  static Stream<void> get deviceChanges => _deviceChanges.stream;

  /// Running transcript while the mic is open.
  static Stream<String> get partials => _partials.stream;

  /// The recognizer stopped on its own (long silence / error) with this text.
  /// In continuous mode it keeps listening into a new utterance.
  static Stream<String> get ended => _ended.stream.map((u) => u.text);

  /// [ended] with the voiceprint of who spoke.
  static Stream<VoiceUtterance> get endedUtterances => _ended.stream;

  /// Something other than the Voice Bar (Voice setup) has the mic; the
  /// Voice Bar steps aside while this is true.
  static final ValueNotifier<bool> borrowed = ValueNotifier<bool>(false);

  /// Mic loudness 0…1, about 25 a second, while the mic is open.
  static Stream<double> get levels => _levels.stream;

  /// What the sound classifier hears in the last second, a few times a
  /// second while the mic is open (macOS): how sure it is of music, crowd
  /// noise (cheering, horns, chatter) and speech, 0…1.
  static Stream<({double music, double crowd, double speech})> get sounds =>
      _sounds.stream;
  static final StreamController<
          ({double music, double crowd, double speech})> _sounds =
      StreamController<({double music, double crowd, double speech})>
          .broadcast();

  static void _ensureHandler() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'level') {
        final v = call.arguments;
        if (v is num) _levels.add(v.toDouble());
        return null;
      }
      switch (call.method) {
        case 'partial':
          _partials
              .add(call.arguments is String ? call.arguments as String : '');
        case 'ended':
          _ended.add(VoiceUtterance.from(call.arguments));
        case 'deviceChanged':
          _deviceChanges.add(null);
        case 'music':
          final m = call.arguments;
          if (m is Map) {
            _sounds.add((
              music: (m['music'] as num?)?.toDouble() ?? 0,
              crowd: (m['crowd'] as num?)?.toDouble() ?? 0,
              speech: (m['speech'] as num?)?.toDouble() ?? 0,
            ));
          }
      }
      return null;
    });
  }

  /// Opens the mic. [hints] are names / verb labels the recognizer should
  /// favour. Throws [PlatformException] when permission is denied or no mic.
  ///
  /// [continuous] keeps the mic open; use [flush] to take each utterance.
  static Future<void> start({
    List<String> hints = const [],
    bool continuous = false,
  }) async {
    _ensureHandler();
    await _channel.invokeMethod<Object?>(
      'start',
      {'hints': hints, 'continuous': continuous},
    );
  }

  /// Continuous mode: end the current utterance and return its text; the
  /// mic keeps listening into the next one.
  static Future<String> flush() async => (await flushUtterance()).text;

  /// [flush] with the voiceprint of who spoke.
  static Future<VoiceUtterance> flushUtterance() async =>
      VoiceUtterance.from(await _channel.invokeMethod<Object?>('flush'));

  /// Closes the mic and returns the final transcript.
  static Future<String> stop() async => (await stopUtterance()).text;

  /// [stop] with the voiceprint of who spoke.
  static Future<VoiceUtterance> stopUtterance() async =>
      VoiceUtterance.from(await _channel.invokeMethod<Object?>('stop'));

  /// Name of the Mac's current microphone ("MacBook Pro Microphone",
  /// "AirPods Pro"…), or null when there is none.
  static Future<String?> inputName() async {
    try {
      return await _channel.invokeMethod<String>('inputName');
    } catch (_) {
      return null;
    }
  }

  /// Opens System Settings → Sound, where the input is chosen.
  static Future<void> openSoundSettings() async {
    try {
      await _channel.invokeMethod<void>('openSoundSettings');
    } catch (_) {}
  }

  static Future<void> cancel() async {
    await _channel.invokeMethod<void>('cancel');
  }
}
