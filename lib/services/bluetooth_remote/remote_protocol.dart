import 'dart:convert';

import 'wheel_categories.dart';

/// FloFile Bluetooth remote GATT UUIDs and JSON message codec.
///
/// Phone (central) writes commands to [rxCharacteristicUuid].
/// Desktop (peripheral) notifies session state on [txCharacteristicUuid].
abstract final class FlofileRemoteBle {
  static const serviceUuid = 'F10F1100-0000-4000-8000-00805F9B34FB';
  static const rxCharacteristicUuid = 'F10F1101-0000-4000-8000-00805F9B34FB';
  static const txCharacteristicUuid = 'F10F1102-0000-4000-8000-00805F9B34FB';

  /// Advertising local-name prefix. Full name is `FF` + 4-digit PIN.
  static const advertisePrefix = 'FF';

  static String advertiseName(String pin) => '$advertisePrefix$pin';

  static String? pinFromAdvertiseName(String? name) {
    final n = (name ?? '').trim().toUpperCase();
    if (!n.startsWith(advertisePrefix)) return null;
    final pin = n.substring(advertisePrefix.length);
    if (pin.length != 4 || int.tryParse(pin) == null) return null;
    return pin;
  }

  /// True when [name] is the BLE advertise code (`FF` + PIN), not a computer name.
  static bool isAdvertiseName(String? name) =>
      pinFromAdvertiseName(name) != null;

  /// Host labels safe to show in UI (rejects empty / placeholders / `FF####`).
  static bool isUsefulHostDisplayName(String? raw) {
    final name = (raw ?? '').trim();
    if (name.isEmpty) return false;
    final lower = name.toLowerCase();
    if (lower == 'flofile' ||
        lower == 'desktop' ||
        lower == 'localhost' ||
        lower == 'unknown' ||
        lower == 'null') {
      return false;
    }
    if (isAdvertiseName(name)) return false;
    return true;
  }
}

class RemotePlayerInfo {
  const RemotePlayerInfo({
    required this.jersey,
    required this.name,
    required this.code,
    this.unit,
    this.position,
    this.favorite = false,
  });

  final String jersey;
  final String name;

  /// Desktop favourite (sport-scoped) — drives the remote's ★ filter.
  final bool favorite;

  /// `h34` / `v88` style code for [CaptionV2Controller.selectPlayerByCode].
  final String code;
  final String? unit;

  /// Short position label (e.g. `G`, `C`, `D`) for goalie designators.
  final String? position;

  bool get isGoalie {
    final pos = (position ?? '').toUpperCase().trim();
    return pos == 'G' || pos == 'GK' || pos == 'GOALIE';
  }

  Map<String, dynamic> toJson() => {
        'jersey': jersey,
        'name': name,
        'code': code,
        if (unit != null) 'unit': unit,
        if (position != null && position!.trim().isNotEmpty) 'pos': position,
        if (favorite) 'fav': true,
      };

  factory RemotePlayerInfo.fromJson(Map<String, dynamic> json) =>
      RemotePlayerInfo(
        jersey: json['jersey']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        code: json['code']?.toString() ?? '',
        unit: json['unit']?.toString(),
        position: (json['pos'] ?? json['position'])?.toString(),
        favorite: json['fav'] == true,
      );
}

class RemoteVerbInfo {
  const RemoteVerbInfo({
    required this.key,
    required this.label,
    this.favorite = false,
    this.blocked = false,
  });

  final String key;
  final String label;
  final bool favorite;

  /// Can't be used at the current game timing (dimmed; host refuses it).
  final bool blocked;

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        if (favorite) 'favorite': true,
        if (blocked) 'blocked': true,
      };

  factory RemoteVerbInfo.fromJson(Map<String, dynamic> json) => RemoteVerbInfo(
        key: json['key']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        favorite: json['favorite'] == true,
        blocked: json['blocked'] == true,
      );
}

/// Coaching staff chip for the remote Also row (`h:headCoach` / `v:headCoach`).
class RemoteStaffInfo {
  const RemoteStaffInfo({
    required this.key,
    required this.abbrev,
    required this.name,
    required this.code,
  });

  /// Staff map key (`headCoach`, …).
  final String key;
  final String abbrev;
  final String name;

  /// `h:headCoach` / `v:headCoach`.
  final String code;

  Map<String, dynamic> toJson() => {
        'key': key,
        'abbrev': abbrev,
        'name': name,
        'code': code,
      };

  factory RemoteStaffInfo.fromJson(Map<String, dynamic> json) =>
      RemoteStaffInfo(
        key: json['key']?.toString() ?? '',
        abbrev: json['abbrev']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        code: json['code']?.toString() ?? '',
      );
}

/// Slim caption-history row for the remote History menu (apply by index on host).
class RemoteCaptionHistoryEntry {
  const RemoteCaptionHistoryEntry({
    required this.body,
    required this.savedAt,
  });

  final String body;
  final DateTime savedAt;

  Map<String, dynamic> toJson() => {
        'body': body,
        'savedAt': savedAt.toIso8601String(),
      };

  factory RemoteCaptionHistoryEntry.fromJson(Map<String, dynamic> json) {
    final savedRaw = json['savedAt']?.toString();
    return RemoteCaptionHistoryEntry(
      body: (json['body'] ?? '').toString(),
      savedAt: savedRaw == null || savedRaw.isEmpty
          ? DateTime.now()
          : (DateTime.tryParse(savedRaw) ?? DateTime.now()),
    );
  }
}

class RemoteSessionState {
  const RemoteSessionState({
    required this.home,
    required this.away,
    required this.verbs,
    this.homeStaff = const [],
    this.awayStaff = const [],
    required this.selectedCodes,
    this.selectedStaffCodes = const [],
    this.alsoHome = const [],
    this.alsoAway = const [],
    this.selectedVerb,
    this.pinnedVerb,
    this.pinnedPlayerCode,
    this.customVerb = '',
    this.customVerbPinned = false,
    this.lastCustomVerb = '',
    this.verbHistory = const [],
    required this.inning,
    required this.maxInning,
    required this.periodLabel,
    this.periodTitle,
    this.regulationCount,
    this.extraLabel,
    this.supportsHalves = false,
    this.quarterMode = true,
    this.timingHalf,
    this.preGame = false,
    this.postGame = false,
    required this.frameIndex,
    required this.frameCount,
    required this.captionPreview,
    this.hostName = 'FloFile',
    this.homeAbbr = 'Home',
    this.awayAbbr = 'Away',
    this.sport = '',
    this.sessionLoading = false,
    this.sessionLoadingLabel,
    this.sessionReady = false,
    this.ftpModeEnabled = false,
    this.ftpLabel = 'FTP',
    this.freeformMode = false,
    this.showPersonalityField = false,
    this.personality = '',
    this.captionHistory = const [],
    this.quickVerbs = const [],
    this.wheelCategories = const [],
  });

  final List<RemotePlayerInfo> home;
  final List<RemotePlayerInfo> away;
  final List<RemoteVerbInfo> verbs;
  final List<RemoteStaffInfo> homeStaff;
  final List<RemoteStaffInfo> awayStaff;
  final List<String> selectedCodes;

  /// Selected coaching staff codes (`h:headCoach`).
  final List<String> selectedStaffCodes;

  /// Selected Also kinds for home: `players` / `name` / `teammates`.
  final List<String> alsoHome;

  /// Selected Also kinds for away.
  final List<String> alsoAway;
  final String? selectedVerb;
  final String? pinnedVerb;

  /// `h34` / `v88` code for the pinned player, if any.
  final String? pinnedPlayerCode;

  /// Free-typed action phrase (clears catalog verb when non-empty).
  final String customVerb;
  final bool customVerbPinned;
  final String lastCustomVerb;

  /// Recent verb keys (newest first), up to 5 — mirrors Verb Index History.
  final List<String> verbHistory;
  final int inning;
  final int maxInning;

  /// Noun used in captions (period / quarter / half / inning).
  final String periodLabel;

  /// Compact track label shown on the remote (PERIOD / QTR / HALF / INNING).
  final String? periodTitle;

  /// Regulation segments before OT/extra. Null = derive from [maxInning].
  final int? regulationCount;

  /// Extra-time chip (OT / ET / X). Null = OT.
  final String? extraLabel;

  /// Basketball/WNBA can switch between halves and quarters.
  final bool supportsHalves;
  final bool quarterMode;

  /// `1H` / `2H` when halves mode is active; null in quarter mode.
  final String? timingHalf;
  final bool preGame;
  final bool postGame;
  final int frameIndex;
  final int frameCount;
  final String captionPreview;
  final String hostName;
  final String homeAbbr;
  final String awayAbbr;
  final String sport;
  final bool? sessionLoading;
  final String? sessionLoadingLabel;
  final bool? sessionReady;

  /// Desktop FTP mode is on — phone may show the FTP dock button.
  final bool ftpModeEnabled;

  /// Short dock label from the host (usually `FTP`).
  final String ftpLabel;

  /// Desktop freeform caption mode.
  final bool freeformMode;

  /// Caption Preferences → show Personality field.
  final bool showPersonalityField;

  /// Personality line shown above the caption (host-authored).
  final String personality;

  /// Recent caption bodies for the History menu (apply by index on host).
  final List<RemoteCaptionHistoryEntry> captionHistory;

  /// User-curated quick-use verb keys (newest first, max 12).
  final List<String> quickVerbs;

  /// Verb-wheel categories (max 6), synced phone ↔ Mac.
  final List<WheelCategory> wheelCategories;

  int get resolvedRegulationCount {
    final explicit = regulationCount;
    if (explicit != null && explicit > 0) return explicit;
    final derived = maxInning - 1;
    return derived.clamp(1, 27);
  }

  String get resolvedPeriodTitle {
    final title = (periodTitle ?? '').trim();
    if (title.isNotEmpty) return title;
    return periodLabel;
  }

  String get resolvedExtraLabel {
    final label = (extraLabel ?? '').trim();
    return label.isEmpty ? 'OT' : label;
  }

  static const empty = RemoteSessionState(
    home: [],
    away: [],
    verbs: [],
    homeStaff: [],
    awayStaff: [],
    selectedCodes: [],
    selectedStaffCodes: [],
    alsoHome: [],
    alsoAway: [],
    inning: 1,
    maxInning: 9,
    periodLabel: 'inning',
    periodTitle: 'Inning',
    regulationCount: 9,
    extraLabel: 'X',
    frameIndex: 0,
    frameCount: 0,
    captionPreview: '',
    sessionLoading: false,
    sessionReady: false,
  );

  RemoteSessionState copyWith({
    List<RemotePlayerInfo>? home,
    List<RemotePlayerInfo>? away,
    List<RemoteVerbInfo>? verbs,
    List<RemoteStaffInfo>? homeStaff,
    List<RemoteStaffInfo>? awayStaff,
    List<String>? selectedCodes,
    List<String>? selectedStaffCodes,
    List<String>? alsoHome,
    List<String>? alsoAway,
    String? selectedVerb,
    bool clearSelectedVerb = false,
    String? pinnedVerb,
    bool clearPinnedVerb = false,
    String? pinnedPlayerCode,
    bool clearPinnedPlayerCode = false,
    String? customVerb,
    bool? customVerbPinned,
    String? lastCustomVerb,
    List<String>? verbHistory,
    int? inning,
    int? maxInning,
    String? periodLabel,
    String? periodTitle,
    int? regulationCount,
    String? extraLabel,
    bool? supportsHalves,
    bool? quarterMode,
    String? timingHalf,
    bool clearTimingHalf = false,
    bool? preGame,
    bool? postGame,
    String? captionPreview,
    int? frameIndex,
    int? frameCount,
    String? hostName,
    String? homeAbbr,
    String? awayAbbr,
    String? sport,
    bool? sessionLoading,
    String? sessionLoadingLabel,
    bool? sessionReady,
    bool? ftpModeEnabled,
    String? ftpLabel,
    bool? freeformMode,
    bool? showPersonalityField,
    String? personality,
    List<RemoteCaptionHistoryEntry>? captionHistory,
    List<String>? quickVerbs,
    List<WheelCategory>? wheelCategories,
  }) =>
      RemoteSessionState(
        home: home ?? this.home,
        away: away ?? this.away,
        verbs: verbs ?? this.verbs,
        homeStaff: homeStaff ?? this.homeStaff,
        awayStaff: awayStaff ?? this.awayStaff,
        selectedCodes: selectedCodes ?? this.selectedCodes,
        selectedStaffCodes: selectedStaffCodes ?? this.selectedStaffCodes,
        alsoHome: alsoHome ?? this.alsoHome,
        alsoAway: alsoAway ?? this.alsoAway,
        selectedVerb:
            clearSelectedVerb ? null : (selectedVerb ?? this.selectedVerb),
        pinnedVerb: clearPinnedVerb ? null : (pinnedVerb ?? this.pinnedVerb),
        pinnedPlayerCode: clearPinnedPlayerCode
            ? null
            : (pinnedPlayerCode ?? this.pinnedPlayerCode),
        customVerb: customVerb ?? this.customVerb,
        customVerbPinned: customVerbPinned ?? this.customVerbPinned,
        lastCustomVerb: lastCustomVerb ?? this.lastCustomVerb,
        verbHistory: verbHistory ?? this.verbHistory,
        inning: inning ?? this.inning,
        maxInning: maxInning ?? this.maxInning,
        periodLabel: periodLabel ?? this.periodLabel,
        periodTitle: periodTitle ?? this.periodTitle,
        regulationCount: regulationCount ?? this.regulationCount,
        extraLabel: extraLabel ?? this.extraLabel,
        supportsHalves: supportsHalves ?? this.supportsHalves,
        quarterMode: quarterMode ?? this.quarterMode,
        timingHalf: clearTimingHalf ? null : (timingHalf ?? this.timingHalf),
        preGame: preGame ?? this.preGame,
        postGame: postGame ?? this.postGame,
        frameIndex: frameIndex ?? this.frameIndex,
        frameCount: frameCount ?? this.frameCount,
        captionPreview: captionPreview ?? this.captionPreview,
        hostName: hostName ?? this.hostName,
        homeAbbr: homeAbbr ?? this.homeAbbr,
        awayAbbr: awayAbbr ?? this.awayAbbr,
        sport: sport ?? this.sport,
        sessionLoading: sessionLoading ?? this.sessionLoading ?? false,
        sessionLoadingLabel: sessionLoadingLabel ?? this.sessionLoadingLabel,
        sessionReady: sessionReady ?? this.sessionReady ?? false,
        ftpModeEnabled: ftpModeEnabled ?? this.ftpModeEnabled,
        ftpLabel: ftpLabel ?? this.ftpLabel,
        freeformMode: freeformMode ?? this.freeformMode,
        showPersonalityField: showPersonalityField ?? this.showPersonalityField,
        personality: personality ?? this.personality,
        captionHistory: captionHistory ?? this.captionHistory,
        quickVerbs: quickVerbs ?? this.quickVerbs,
        wheelCategories: wheelCategories ?? this.wheelCategories,
      );

  RemoteSessionState copyWithHostName(String name) => copyWith(hostName: name);

  /// Fingerprint of heavy catalog fields — when this changes, push a full state.
  String get catalogFingerprint =>
      '$sport|$homeAbbr|$awayAbbr|${home.length}|${away.length}|${verbs.length}|'
      '${homeStaff.length}|${awayStaff.length}|'
      '${home.map((e) => '${e.code}:${e.name}:${e.favorite ? 1 : 0}').join(',')}|'
      '${away.map((e) => '${e.code}:${e.name}:${e.favorite ? 1 : 0}').join(',')}|'
      '${homeStaff.map((e) => e.code).join(',')}|'
      '${awayStaff.map((e) => e.code).join(',')}|'
      '${verbs.map((e) => '${e.key}:${e.favorite ? 1 : 0}${e.blocked ? 'x' : ''}').join(',')}|'
      '${verbHistory.join(',')}|'
      '${quickVerbs.join(',')}|'
      '${wheelCategories.map((e) => '${e.id}:${e.name}:${e.verbKeys.join('+')}').join(';')}';

  /// Small live-update payload (no roster/verb lists).
  Map<String, dynamic> toPatchJson() => {
        't': 'patch',
        'selectedCodes': selectedCodes,
        'selectedStaffCodes': selectedStaffCodes,
        'alsoHome': alsoHome,
        'alsoAway': alsoAway,
        'selectedVerb': selectedVerb,
        'pinnedVerb': pinnedVerb,
        'pinnedPlayerCode': pinnedPlayerCode,
        'customVerb': customVerb,
        'customVerbPinned': customVerbPinned,
        'lastCustomVerb': lastCustomVerb,
        'verbHistory': verbHistory,
        'inning': inning,
        'maxInning': maxInning,
        'periodLabel': periodLabel,
        'periodTitle': periodTitle,
        'regulationCount': regulationCount,
        'extraLabel': extraLabel,
        'supportsHalves': supportsHalves,
        'quarterMode': quarterMode,
        'timingHalf': timingHalf,
        'preGame': preGame,
        'postGame': postGame,
        'frameIndex': frameIndex,
        'frameCount': frameCount,
        'captionPreview': captionPreview,
        'hostName': hostName,
        'sessionLoading': sessionLoading,
        'sessionLoadingLabel': sessionLoadingLabel,
        'sessionReady': sessionReady,
        'ftpModeEnabled': ftpModeEnabled,
        'ftpLabel': ftpLabel,
        'freeformMode': freeformMode,
        'showPersonalityField': showPersonalityField,
        'personality': personality,
        'captionHistory': captionHistory.map((e) => e.toJson()).toList(),
        'quickVerbs': quickVerbs,
        'wheelCategories': encodeWheelCategories(wheelCategories),
      };

  /// Merge a [toPatchJson] / `t:patch` message into this session.
  RemoteSessionState applyPatch(Map<String, dynamic> json) {
    T pick<T>(String key, T current, T Function(dynamic raw) map) {
      if (!json.containsKey(key)) return current;
      return map(json[key]);
    }

    List<String> stringList(String key, List<String> current) {
      if (!json.containsKey(key)) return current;
      final raw = json[key];
      if (raw is! List) return current;
      return [for (final c in raw) c.toString()];
    }

    final codesRaw = json['selectedCodes'];
    final codes = codesRaw is List
        ? [for (final c in codesRaw) c.toString()]
        : selectedCodes;

    final halfRaw = json.containsKey('timingHalf')
        ? json['timingHalf']?.toString().trim().toUpperCase()
        : timingHalf;
    final nextHalf = (halfRaw == '1H' || halfRaw == '2H') ? halfRaw : null;

    return RemoteSessionState(
      home: home,
      away: away,
      verbs: verbs,
      homeStaff: homeStaff,
      awayStaff: awayStaff,
      selectedCodes: json.containsKey('selectedCodes') ? codes : selectedCodes,
      selectedStaffCodes: stringList('selectedStaffCodes', selectedStaffCodes),
      alsoHome: stringList('alsoHome', alsoHome),
      alsoAway: stringList('alsoAway', alsoAway),
      selectedVerb: pick<String?>(
        'selectedVerb',
        selectedVerb,
        (raw) {
          final s = raw?.toString();
          return (s == null || s.isEmpty) ? null : s;
        },
      ),
      pinnedVerb: pick<String?>(
        'pinnedVerb',
        pinnedVerb,
        (raw) {
          final s = raw?.toString();
          return (s == null || s.isEmpty) ? null : s;
        },
      ),
      pinnedPlayerCode: pick<String?>(
        'pinnedPlayerCode',
        pinnedPlayerCode,
        (raw) {
          final s = raw?.toString();
          return (s == null || s.isEmpty) ? null : s;
        },
      ),
      customVerb: pick<String>(
        'customVerb',
        customVerb,
        (raw) => raw?.toString() ?? '',
      ),
      customVerbPinned: pick<bool>(
        'customVerbPinned',
        customVerbPinned,
        (raw) => raw == true,
      ),
      lastCustomVerb: pick<String>(
        'lastCustomVerb',
        lastCustomVerb,
        (raw) => raw?.toString() ?? '',
      ),
      verbHistory: stringList('verbHistory', verbHistory),
      inning: pick<int>(
        'inning',
        inning,
        (raw) => (raw as num?)?.toInt() ?? inning,
      ),
      maxInning: pick<int>(
        'maxInning',
        maxInning,
        (raw) => (raw as num?)?.toInt() ?? maxInning,
      ),
      periodLabel: pick<String>(
        'periodLabel',
        periodLabel,
        (raw) => raw?.toString() ?? periodLabel,
      ),
      periodTitle: pick<String?>(
        'periodTitle',
        periodTitle,
        (raw) => raw?.toString(),
      ),
      regulationCount: pick<int?>(
        'regulationCount',
        regulationCount,
        (raw) => (raw as num?)?.toInt(),
      ),
      extraLabel: pick<String?>(
        'extraLabel',
        extraLabel,
        (raw) => raw?.toString(),
      ),
      supportsHalves: pick<bool>(
        'supportsHalves',
        supportsHalves,
        (raw) => raw == true,
      ),
      quarterMode: pick<bool>(
        'quarterMode',
        quarterMode,
        (raw) => raw == true,
      ),
      timingHalf: json.containsKey('timingHalf') ? nextHalf : timingHalf,
      preGame: pick<bool>('preGame', preGame, (raw) => raw == true),
      postGame: pick<bool>('postGame', postGame, (raw) => raw == true),
      frameIndex: pick<int>(
        'frameIndex',
        frameIndex,
        (raw) => (raw as num?)?.toInt() ?? frameIndex,
      ),
      frameCount: pick<int>(
        'frameCount',
        frameCount,
        (raw) => (raw as num?)?.toInt() ?? frameCount,
      ),
      captionPreview: pick<String>(
        'captionPreview',
        captionPreview,
        (raw) => raw?.toString() ?? '',
      ),
      hostName: pick<String>(
        'hostName',
        hostName,
        (raw) => raw?.toString() ?? hostName,
      ),
      homeAbbr: homeAbbr,
      awayAbbr: awayAbbr,
      sport: sport,
      sessionLoading: pick<bool?>(
        'sessionLoading',
        sessionLoading,
        (raw) => raw == true,
      ),
      sessionLoadingLabel: pick<String?>(
        'sessionLoadingLabel',
        sessionLoadingLabel,
        (raw) => raw?.toString(),
      ),
      sessionReady: pick<bool?>(
        'sessionReady',
        sessionReady,
        (raw) => raw == true,
      ),
      ftpModeEnabled: pick<bool>(
        'ftpModeEnabled',
        ftpModeEnabled,
        (raw) => raw == true,
      ),
      ftpLabel: pick<String>(
        'ftpLabel',
        ftpLabel,
        (raw) {
          final s = raw?.toString().trim() ?? '';
          return s.isEmpty ? ftpLabel : s;
        },
      ),
      freeformMode: pick<bool>(
        'freeformMode',
        freeformMode,
        (raw) => raw == true,
      ),
      showPersonalityField: pick<bool>(
        'showPersonalityField',
        showPersonalityField,
        (raw) => raw == true,
      ),
      personality: pick<String>(
        'personality',
        personality,
        (raw) => raw?.toString() ?? '',
      ),
      captionHistory: () {
        if (!json.containsKey('captionHistory')) return captionHistory;
        final raw = json['captionHistory'];
        if (raw is! List) return captionHistory;
        return [
          for (final item in raw)
            if (item is Map)
              RemoteCaptionHistoryEntry.fromJson(
                Map<String, dynamic>.from(item),
              ),
        ];
      }(),
      quickVerbs: stringList('quickVerbs', quickVerbs),
      wheelCategories: json.containsKey('wheelCategories')
          ? decodeWheelCategories(json['wheelCategories'])
          : wheelCategories,
    );
  }

  Map<String, dynamic> toJson() => {
        't': 'state',
        'home': home.map((e) => e.toJson()).toList(),
        'away': away.map((e) => e.toJson()).toList(),
        'verbs': verbs.map((e) => e.toJson()).toList(),
        'homeStaff': homeStaff.map((e) => e.toJson()).toList(),
        'awayStaff': awayStaff.map((e) => e.toJson()).toList(),
        'selectedCodes': selectedCodes,
        'selectedStaffCodes': selectedStaffCodes,
        'alsoHome': alsoHome,
        'alsoAway': alsoAway,
        'selectedVerb': selectedVerb,
        'pinnedVerb': pinnedVerb,
        'pinnedPlayerCode': pinnedPlayerCode,
        'customVerb': customVerb,
        'customVerbPinned': customVerbPinned,
        'lastCustomVerb': lastCustomVerb,
        'verbHistory': verbHistory,
        'inning': inning,
        'maxInning': maxInning,
        'periodLabel': periodLabel,
        'periodTitle': periodTitle,
        'regulationCount': regulationCount,
        'extraLabel': extraLabel,
        'supportsHalves': supportsHalves,
        'quarterMode': quarterMode,
        'timingHalf': timingHalf,
        'preGame': preGame,
        'postGame': postGame,
        'frameIndex': frameIndex,
        'frameCount': frameCount,
        'captionPreview': captionPreview,
        'hostName': hostName,
        'homeAbbr': homeAbbr,
        'awayAbbr': awayAbbr,
        'sport': sport,
        'sessionLoading': sessionLoading,
        'sessionLoadingLabel': sessionLoadingLabel,
        'sessionReady': sessionReady,
        'ftpModeEnabled': ftpModeEnabled,
        'ftpLabel': ftpLabel,
        'freeformMode': freeformMode,
        'showPersonalityField': showPersonalityField,
        'personality': personality,
        'captionHistory': captionHistory.map((e) => e.toJson()).toList(),
        'quickVerbs': quickVerbs,
        'wheelCategories': encodeWheelCategories(wheelCategories),
      };

  factory RemoteSessionState.fromJson(Map<String, dynamic> json) {
    List<RemotePlayerInfo> players(dynamic raw) {
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            RemotePlayerInfo.fromJson(Map<String, dynamic>.from(item)),
      ];
    }

    List<RemoteVerbInfo> verbs(dynamic raw) {
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            RemoteVerbInfo.fromJson(Map<String, dynamic>.from(item)),
      ];
    }

    List<RemoteStaffInfo> staff(dynamic raw) {
      if (raw is! List) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            RemoteStaffInfo.fromJson(Map<String, dynamic>.from(item)),
      ];
    }

    List<String> stringList(dynamic raw) {
      if (raw is! List) return const [];
      return [for (final c in raw) c.toString()];
    }

    final codesRaw = json['selectedCodes'];
    final codes = codesRaw is List
        ? [for (final c in codesRaw) c.toString()]
        : const <String>[];

    final halfRaw = json['timingHalf']?.toString().trim().toUpperCase();
    final timingHalf = (halfRaw == '1H' || halfRaw == '2H') ? halfRaw : null;

    return RemoteSessionState(
      home: players(json['home']),
      away: players(json['away']),
      verbs: verbs(json['verbs']),
      homeStaff: staff(json['homeStaff']),
      awayStaff: staff(json['awayStaff']),
      selectedCodes: codes,
      selectedStaffCodes: stringList(json['selectedStaffCodes']),
      alsoHome: stringList(json['alsoHome']),
      alsoAway: stringList(json['alsoAway']),
      selectedVerb: json['selectedVerb']?.toString(),
      pinnedVerb: json['pinnedVerb']?.toString(),
      pinnedPlayerCode: json['pinnedPlayerCode']?.toString(),
      customVerb: json['customVerb']?.toString() ?? '',
      customVerbPinned: json['customVerbPinned'] == true,
      lastCustomVerb: json['lastCustomVerb']?.toString() ?? '',
      verbHistory: stringList(json['verbHistory']),
      inning: (json['inning'] as num?)?.toInt() ?? 1,
      maxInning: (json['maxInning'] as num?)?.toInt() ?? 9,
      periodLabel: json['periodLabel']?.toString() ?? 'inning',
      periodTitle: json['periodTitle']?.toString(),
      regulationCount: (json['regulationCount'] as num?)?.toInt(),
      extraLabel: json['extraLabel']?.toString(),
      supportsHalves: json['supportsHalves'] == true,
      // Older hosts omit this; default to quarters when halves aren't offered.
      quarterMode:
          json.containsKey('quarterMode') ? json['quarterMode'] == true : true,
      timingHalf: timingHalf,
      preGame: json['preGame'] == true,
      postGame: json['postGame'] == true,
      frameIndex: (json['frameIndex'] as num?)?.toInt() ?? 0,
      frameCount: (json['frameCount'] as num?)?.toInt() ?? 0,
      captionPreview: json['captionPreview']?.toString() ?? '',
      hostName: json['hostName']?.toString() ?? 'FloFile',
      homeAbbr: json['homeAbbr']?.toString() ?? 'Home',
      awayAbbr: json['awayAbbr']?.toString() ?? 'Away',
      sport: json['sport']?.toString() ?? '',
      sessionLoading: json['sessionLoading'] == true,
      sessionLoadingLabel: json['sessionLoadingLabel']?.toString(),
      // Missing key = older host; treat as ready so players/verbs still show.
      sessionReady: json.containsKey('sessionReady')
          ? json['sessionReady'] == true
          : true,
      ftpModeEnabled: json['ftpModeEnabled'] == true,
      ftpLabel: () {
        final s = json['ftpLabel']?.toString().trim() ?? '';
        return s.isEmpty ? 'FTP' : s;
      }(),
      freeformMode: json['freeformMode'] == true,
      showPersonalityField: json['showPersonalityField'] == true,
      personality: json['personality']?.toString() ?? '',
      captionHistory: () {
        final raw = json['captionHistory'];
        if (raw is! List) return const <RemoteCaptionHistoryEntry>[];
        return [
          for (final item in raw)
            if (item is Map)
              RemoteCaptionHistoryEntry.fromJson(
                Map<String, dynamic>.from(item),
              ),
        ];
      }(),
      quickVerbs: stringList(json['quickVerbs']),
      wheelCategories: decodeWheelCategories(json['wheelCategories']),
    );
  }
}

enum RemoteCommandOp {
  hello,
  player,
  playerPin,

  /// Toggle a coaching-staff Also chip (`code` = `h:headCoach`).
  staff,

  /// Toggle Players / Team / Teams (`code` = `h:players` / `h:name` / `h:teammates`).
  also,

  verb,
  verbPin,

  /// Toggle favorite on a catalog verb.
  verbFavorite,

  /// Toggle quick-use strip membership for a catalog verb.
  verbQuick,

  /// Replace verb-wheel categories (`text` = JSON array).
  wheelCategories,
  clear,
  copy,
  paste,
  pasteLast,
  next,
  prev,
  save,

  /// Save current frame and step to the previous frame.
  savePrev,

  /// Save current frame and FTP (same as Mac/mobile FTP button).
  ftp,

  inning,
  half,
  quarterMode,
  pre,
  post,

  /// Set the typed caption override (`text` payload).
  caption,

  /// Set the free-typed custom verb (`text` payload).
  customVerb,

  /// Toggle pin on the custom verb.
  customVerbPin,

  /// Restore [RemoteSessionState.lastCustomVerb] into the custom field.
  customVerbLast,

  /// Phone opened the Remote UI — desktop should enter Big Picture.
  remoteOpen,

  /// Phone left the Remote UI (the pair may stay up in the background).
  remoteClose,

  /// Reset the current frame caption (desktop Refresh).
  refresh,

  /// Toggle freeform caption mode (`on` payload).
  freeform,

  /// Apply [RemoteSessionState.captionHistory] entry by index (`value`).
  historySelect,

  /// Phone Remote view (team tab / players-vs-verbs page / football unit) so
  /// the desktop Big Picture remote mirrors what the phone is showing.
  /// `text` = JSON from [RemoteViewState.toJson]. UI only — no session change.
  view,

  /// Sentinel for ops from a newer client this build does not understand.
  unsupported,
}

class RemoteCommand {
  const RemoteCommand({
    required this.op,
    this.code,
    this.verbKey,
    this.inning,
    this.half,
    this.enabled,
    this.pin,
    this.deviceName,
    this.text,
  });

  final RemoteCommandOp op;
  final String? code;
  final String? verbKey;
  final int? inning;

  /// `1H` / `2H` for [RemoteCommandOp.half].
  final String? half;

  /// Bool payload for [RemoteCommandOp.quarterMode], [RemoteCommandOp.pre],
  /// and [RemoteCommandOp.post].
  final bool? enabled;
  final String? pin;

  /// Friendly name of the phone/remote, sent with [RemoteCommandOp.hello].
  final String? deviceName;

  /// Caption / custom-verb body for [RemoteCommandOp.caption] and
  /// [RemoteCommandOp.customVerb].
  final String? text;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      't': 'cmd',
      'op': op.name,
    };
    if (code != null) map['code'] = code;
    if (verbKey != null) map['key'] = verbKey;
    if (inning != null) map['value'] = inning;
    if (half != null) map['half'] = half;
    if (enabled != null) map['on'] = enabled;
    if (pin != null) map['pin'] = pin;
    if (deviceName != null) map['name'] = deviceName;
    if (text != null) map['text'] = text;
    return map;
  }

  factory RemoteCommand.fromJson(Map<String, dynamic> json) {
    final opName = json['op']?.toString() ?? '';
    final op = RemoteCommandOp.values.firstWhere(
      (e) => e.name == opName && e != RemoteCommandOp.unsupported,
      orElse: () => RemoteCommandOp.unsupported,
    );
    final halfRaw = json['half']?.toString().trim().toUpperCase();
    final half = (halfRaw == '1H' || halfRaw == '2H') ? halfRaw : null;
    bool? enabled;
    if (json.containsKey('on')) {
      enabled = json['on'] == true;
    } else if (json['value'] is num) {
      // Older/simple clients may send 0/1 in value for bool ops.
      enabled = (json['value'] as num).toInt() != 0;
    }
    return RemoteCommand(
      op: op,
      code: json['code']?.toString(),
      verbKey: json['key']?.toString(),
      inning: (json['value'] as num?)?.toInt(),
      half: half,
      enabled: enabled,
      pin: json['pin']?.toString(),
      deviceName: json['name']?.toString(),
      text: json['text']?.toString(),
    );
  }

  static RemoteCommand hello(String pin, {String? deviceName}) => RemoteCommand(
      op: RemoteCommandOp.hello, pin: pin, deviceName: deviceName);

  static RemoteCommand player(String code) =>
      RemoteCommand(op: RemoteCommandOp.player, code: code);

  static RemoteCommand playerPin(String code) =>
      RemoteCommand(op: RemoteCommandOp.playerPin, code: code);

  static RemoteCommand staff(String code) =>
      RemoteCommand(op: RemoteCommandOp.staff, code: code);

  static RemoteCommand also(String code) =>
      RemoteCommand(op: RemoteCommandOp.also, code: code);

  static RemoteCommand verb(String key) =>
      RemoteCommand(op: RemoteCommandOp.verb, verbKey: key);

  static RemoteCommand verbPin(String key) =>
      RemoteCommand(op: RemoteCommandOp.verbPin, verbKey: key);

  static RemoteCommand verbFavorite(String key) =>
      RemoteCommand(op: RemoteCommandOp.verbFavorite, verbKey: key);

  static RemoteCommand verbQuick(String key) =>
      RemoteCommand(op: RemoteCommandOp.verbQuick, verbKey: key);

  static RemoteCommand setWheelCategories(String jsonText) =>
      RemoteCommand(op: RemoteCommandOp.wheelCategories, text: jsonText);

  static const clear = RemoteCommand(op: RemoteCommandOp.clear);
  static const copy = RemoteCommand(op: RemoteCommandOp.copy);
  static const paste = RemoteCommand(op: RemoteCommandOp.paste);
  static const pasteLast = RemoteCommand(op: RemoteCommandOp.pasteLast);
  static const next = RemoteCommand(op: RemoteCommandOp.next);
  static const prev = RemoteCommand(op: RemoteCommandOp.prev);
  static const save = RemoteCommand(op: RemoteCommandOp.save);
  static const savePrev = RemoteCommand(op: RemoteCommandOp.savePrev);
  static const ftp = RemoteCommand(op: RemoteCommandOp.ftp);

  static RemoteCommand setInning(int value) =>
      RemoteCommand(op: RemoteCommandOp.inning, inning: value);

  static RemoteCommand setHalf(String half) =>
      RemoteCommand(op: RemoteCommandOp.half, half: half);

  static RemoteCommand setQuarterMode(bool quarters) =>
      RemoteCommand(op: RemoteCommandOp.quarterMode, enabled: quarters);

  static RemoteCommand setPre(bool on) =>
      RemoteCommand(op: RemoteCommandOp.pre, enabled: on);

  static RemoteCommand setPost(bool on) =>
      RemoteCommand(op: RemoteCommandOp.post, enabled: on);

  static RemoteCommand setCaption(String text) =>
      RemoteCommand(op: RemoteCommandOp.caption, text: text);

  static RemoteCommand setCustomVerb(String text) =>
      RemoteCommand(op: RemoteCommandOp.customVerb, text: text);

  static const toggleCustomVerbPin =
      RemoteCommand(op: RemoteCommandOp.customVerbPin);

  static const useLastCustomVerb =
      RemoteCommand(op: RemoteCommandOp.customVerbLast);

  static const remoteOpen = RemoteCommand(op: RemoteCommandOp.remoteOpen);
  static const remoteClose = RemoteCommand(op: RemoteCommandOp.remoteClose);

  static const refresh = RemoteCommand(op: RemoteCommandOp.refresh);

  static RemoteCommand setFreeform(bool on) =>
      RemoteCommand(op: RemoteCommandOp.freeform, enabled: on);

  static RemoteCommand historySelect(int index) =>
      RemoteCommand(op: RemoteCommandOp.historySelect, inning: index);

  static RemoteCommand view(RemoteViewState state) => RemoteCommand(
        op: RemoteCommandOp.view,
        text: jsonEncode(state.toJson()),
      );
}

/// What the phone Remote is showing — mirrored by the desktop Big Picture
/// remote so presses on the phone land on the same page on screen.
class RemoteViewState {
  const RemoteViewState({
    required this.awayTeam,
    required this.showingVerbs,
    this.homeUnit = 'off',
    this.awayUnit = 'off',
  });

  final bool awayTeam;
  final bool showingVerbs;

  /// Football unit filter name (`off` / `def` / `st`).
  final String homeUnit;
  final String awayUnit;

  Map<String, dynamic> toJson() => {
        'team': awayTeam ? 'away' : 'home',
        'page': showingVerbs ? 'verbs' : 'players',
        'hu': homeUnit,
        'au': awayUnit,
      };

  static RemoteViewState? tryParse(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      return RemoteViewState(
        awayTeam: json['team'] == 'away',
        showingVerbs: json['page'] == 'verbs',
        homeUnit: json['hu']?.toString() ?? 'off',
        awayUnit: json['au']?.toString() ?? 'off',
      );
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteViewState &&
      other.awayTeam == awayTeam &&
      other.showingVerbs == showingVerbs &&
      other.homeUnit == homeUnit &&
      other.awayUnit == awayUnit;

  @override
  int get hashCode => Object.hash(awayTeam, showingVerbs, homeUnit, awayUnit);
}

class RemoteAck {
  const RemoteAck({required this.ok, this.error, this.hostName});

  final bool ok;
  final String? error;

  /// Desktop computer name, returned on a successful hello.
  final String? hostName;

  Map<String, dynamic> toJson() => {
        't': 'ack',
        'ok': ok,
        if (error != null) 'error': error,
        if (hostName != null) 'hostName': hostName,
      };

  factory RemoteAck.fromJson(Map<String, dynamic> json) => RemoteAck(
        ok: json['ok'] == true,
        error: json['error']?.toString(),
        hostName: json['hostName']?.toString(),
      );
}

List<int> encodeRemoteMessage(Map<String, dynamic> json) =>
    utf8.encode(jsonEncode(json));

Map<String, dynamic>? decodeRemoteMessage(List<int> bytes) {
  try {
    final raw = utf8.decode(bytes);
    final decoded = jsonDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return null;
}

/// Split a large payload into BLE-friendly packets (`t: chunk` when needed).
///
/// [maxWireBytes] is the **on-the-wire** size cap (ATT payload). Default 180
/// fits typical negotiated MTUs. Raw slice size is derived so base64 + JSON
/// wrapper still fits — oversized packets were dropping full session state.
List<List<int>> encodeRemoteMessageChunked(
  Map<String, dynamic> json, {
  int maxWireBytes = 180,
}) {
  final full = encodeRemoteMessage(json);
  if (full.length <= maxWireBytes) return [full];

  // Overhead for {"t":"chunk","id":…,"i":…,"n":…,"d":"…"} plus base64 4/3.
  final sliceMax = (((maxWireBytes - 72) * 3) ~/ 4).clamp(40, 120);
  final slices = <List<int>>[];
  for (var offset = 0; offset < full.length;) {
    var len = sliceMax;
    if (offset + len > full.length) len = full.length - offset;
    var slice = full.sublist(offset, offset + len);
    while (slice.length > 24) {
      final trial = encodeRemoteMessage({
        't': 'chunk',
        'id': 999999999,
        'i': 99,
        'n': 99,
        'd': base64Encode(slice),
      });
      if (trial.length <= maxWireBytes) break;
      len = (slice.length * 3) ~/ 4;
      if (len < 24) len = 24;
      slice = full.sublist(offset, offset + len);
    }
    slices.add(slice);
    offset += slice.length;
  }

  final id = DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final n = slices.length;
  return [
    for (var i = 0; i < n; i++)
      encodeRemoteMessage({
        't': 'chunk',
        'id': id,
        'i': i,
        'n': n,
        'd': base64Encode(slices[i]),
      }),
  ];
}

/// Reassembles [encodeRemoteMessageChunked] payloads. Returns a complete
/// message map when the last chunk arrives; otherwise null.
class RemoteChunkAssembler {
  int? _id;
  int _n = 0;
  final Map<int, List<int>> _parts = {};

  Map<String, dynamic>? take(Map<String, dynamic> json) {
    if (json['t']?.toString() != 'chunk') return json;
    final id = (json['id'] as num?)?.toInt();
    final i = (json['i'] as num?)?.toInt();
    final n = (json['n'] as num?)?.toInt();
    final d = json['d']?.toString();
    if (id == null || i == null || n == null || d == null) return null;
    if (_id != id) {
      _id = id;
      _n = n;
      _parts.clear();
    }
    try {
      _parts[i] = base64Decode(d);
    } catch (_) {
      return null;
    }
    if (_parts.length < _n) return null;
    final bytes = <int>[];
    for (var p = 0; p < _n; p++) {
      final part = _parts[p];
      if (part == null) return null;
      bytes.addAll(part);
    }
    _id = null;
    _parts.clear();
    return decodeRemoteMessage(bytes);
  }
}
