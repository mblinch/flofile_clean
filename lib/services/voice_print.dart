import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'voice_pick_channel.dart';

/// How close a voice must be to the voiceprint to count as the user.
enum VoiceIdStrictness { loose, normal, strict }

extension VoiceIdStrictnessLabel on VoiceIdStrictness {
  String get label => switch (this) {
        VoiceIdStrictness.loose => 'Loose',
        VoiceIdStrictness.normal => 'Normal',
        VoiceIdStrictness.strict => 'Strict',
      };

  /// Limit, in multiples of how much the user's own setup lines differ from
  /// each other.
  double get factor => switch (this) {
        VoiceIdStrictness.loose => 2.6,
        VoiceIdStrictness.normal => 2.0,
        VoiceIdStrictness.strict => 1.5,
      };
}

/// The verdict on one utterance.
class VoiceMatch {
  const VoiceMatch({
    required this.isYou,
    required this.distance,
    required this.limit,
    this.tooShort = false,
  });

  /// Counts as the user (always true when [tooShort]; the caller decides).
  final bool isYou;
  final double distance;
  final double limit;

  /// Too little speech to tell who it was.
  final bool tooShort;

  /// 0…1 for a meter: 1 right on the voiceprint, 0.5 at the limit.
  double get closeness =>
      limit <= 0 ? 0 : (1 - distance / (2 * limit)).clamp(0.0, 1.0);
}

/// The user's voice, from the lines read at Voice setup. Each later
/// utterance's voiceprint is compared with it (see [match]).
///
/// The voiceprint is the average shape of the voice (MFCCs) and how much it
/// moves; distance is measured in units of how much the user's own setup
/// lines vary, so it adapts to the mic and the voice.
class VoicePrintProfile {
  VoicePrintProfile({
    required this.samples,
    required this.sampleFrames,
    this.enabled = true,
    this.strictness = VoiceIdStrictness.normal,
  }) {
    _derive();
  }

  /// Fewest setup lines that make a voiceprint.
  static const minSamples = 4;

  /// Less speech than this (10 ms frames) can't be told apart.
  static const minFrames = 20;

  final List<List<double>> samples;
  final List<int> sampleFrames;

  /// Voice Bar only acts on the user's voice.
  final bool enabled;
  final VoiceIdStrictness strictness;

  late List<double> _mean;
  late List<double> _scale;

  /// Typical distance of one setup line from the rest.
  late double _base;
  late double _refFrames;

  VoicePrintProfile copyWith({
    bool? enabled,
    VoiceIdStrictness? strictness,
  }) =>
      VoicePrintProfile(
        samples: samples,
        sampleFrames: sampleFrames,
        enabled: enabled ?? this.enabled,
        strictness: strictness ?? this.strictness,
      );

  static (List<double>, List<double>) _stats(List<List<double>> rows) {
    final dims = rows.first.length;
    final mean = List<double>.filled(dims, 0);
    for (final r in rows) {
      for (var d = 0; d < dims; d++) {
        mean[d] += r[d] / rows.length;
      }
    }
    final sd = List<double>.filled(dims, 0);
    for (final r in rows) {
      for (var d = 0; d < dims; d++) {
        final diff = r[d] - mean[d];
        sd[d] += diff * diff / rows.length;
      }
    }
    for (var d = 0; d < dims; d++) {
      sd[d] = math.sqrt(sd[d]);
    }
    // Floor tiny spreads so one steady dimension can't dominate.
    final avg = sd.reduce((a, b) => a + b) / dims;
    final floor = math.max(avg * 0.35, 1e-3);
    return (mean, [for (final v in sd) math.max(v, floor)]);
  }

  static double _distance(
    List<double> x,
    List<double> mean,
    List<double> scale,
  ) {
    var sum = 0.0;
    for (var d = 0; d < mean.length; d++) {
      final z = (x[d] - mean[d]) / scale[d];
      sum += z * z;
    }
    return math.sqrt(sum / mean.length);
  }

  void _derive() {
    final (mean, scale) = _stats(samples);
    _mean = mean;
    _scale = scale;
    // Leave-one-out: how far each setup line sits from the others.
    final loo = <double>[];
    for (var i = 0; i < samples.length; i++) {
      final rest = [
        for (var j = 0; j < samples.length; j++)
          if (j != i) samples[j],
      ];
      final (m, s) = _stats(rest);
      loo.add(_distance(samples[i], m, s));
    }
    loo.sort();
    _base = math.max(loo[loo.length ~/ 2], 0.6);
    final frames = [...sampleFrames]..sort();
    _refFrames = frames[frames.length ~/ 2].toDouble();
  }

  /// Is [print] (from [VoiceUtterance.print]) the user's voice?
  ///
  /// [slack] widens the limit (1 = as recorded). A voice comes through a
  /// different microphone sounding different, so other mics get more room.
  VoiceMatch match(List<double> print, int frames, {double slack = 1}) {
    if (print.length != _mean.length || frames < minFrames) {
      return const VoiceMatch(
        isYou: true,
        distance: 0,
        limit: 0,
        tooShort: true,
      );
    }
    // Short phrases wobble more; give them more room.
    final shortness =
        math.sqrt(_refFrames / math.max(frames, 1)).clamp(1.0, 2.2);
    final limit = _base * strictness.factor * shortness * slack;
    final distance = _distance(print, _mean, _scale);
    return VoiceMatch(
      isYou: distance <= limit,
      distance: distance,
      limit: limit,
    );
  }

  Map<String, Object?> toJson() => {
        'v': 1,
        'samples': samples,
        'frames': sampleFrames,
        'enabled': enabled,
        'strictness': strictness.name,
      };

  static VoicePrintProfile? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final s = raw['samples'];
    final f = raw['frames'];
    if (s is! List || f is! List || s.length < minSamples) return null;
    try {
      final samples = [
        for (final row in s)
          [for (final v in row as List) (v as num).toDouble()],
      ];
      if (samples.any((r) => r.length != samples.first.length)) return null;
      return VoicePrintProfile(
        samples: samples,
        sampleFrames: [for (final v in f) (v as num).toInt()],
        enabled: raw['enabled'] != false,
        strictness: VoiceIdStrictness.values.firstWhere(
          (v) => v.name == raw['strictness'],
          orElse: () => VoiceIdStrictness.normal,
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Saved voiceprint (on this Mac only).
class VoicePrintStore {
  VoicePrintStore._();

  static const _key = 'voice_id_profile_v1';

  /// Null until Voice setup is done.
  static final ValueNotifier<VoicePrintProfile?> profile =
      ValueNotifier<VoicePrintProfile?>(null);
  static bool _loaded = false;

  static const _micKey = 'voice_id_mic_v1';

  /// The microphone the voiceprint was recorded on. A voice sounds different
  /// through another mic (a Bluetooth headset especially), so the print only
  /// counts on this one. Null: recorded before this was tracked.
  static final ValueNotifier<String?> mic = ValueNotifier<String?>(null);

  /// Whether the print can be trusted on the mic named [current].
  static bool fitsMic(String? current) {
    if (current == null) return true;
    final recorded = mic.value;
    if (recorded != null) return recorded == current;
    // Older prints: recorded on the Mac's own microphone.
    final c = current.toLowerCase();
    return c.contains('macbook') ||
        c.contains('built-in') ||
        c.contains('imac') ||
        c.contains('studio display');
  }

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    mic.value = prefs.getString(_micKey);
    final raw = prefs.getString(_key);
    if (raw == null) return;
    try {
      profile.value = VoicePrintProfile.fromJson(jsonDecode(raw));
    } catch (_) {}
  }

  static Future<void> save(VoicePrintProfile? value) async {
    _loaded = true;
    final old = profile.value;
    profile.value = value;
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(_key);
      await prefs.remove(_micKey);
      mic.value = null;
    } else {
      // New recordings (not just a switch flipped): note which mic.
      if (old == null || !identical(old.samples, value.samples)) {
        final name = await VoicePickChannel.inputName();
        if (name != null) {
          mic.value = name;
          await prefs.setString(_micKey, name);
        }
      }
      await prefs.setString(_key, jsonEncode(value.toJson()));
    }
  }
}
