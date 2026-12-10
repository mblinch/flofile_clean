/// Verb-wheel category prefs — up to 6 per sport, each with ≤8 verb keys.
library;

enum WheelCategorySituation {
  pre,
  post,
  inGame,
  goalie,
}

class WheelCategory {
  const WheelCategory({
    required this.id,
    required this.name,
    required this.verbKeys,
    required this.situation,
  });

  final String id;
  final String name;
  final List<String> verbKeys;
  final WheelCategorySituation situation;

  WheelCategory copyWith({
    String? id,
    String? name,
    List<String>? verbKeys,
    WheelCategorySituation? situation,
  }) {
    return WheelCategory(
      id: id ?? this.id,
      name: name ?? this.name,
      verbKeys: verbKeys ?? this.verbKeys,
      situation: situation ?? this.situation,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'verbs': verbKeys,
        'situation': situation.name,
      };

  factory WheelCategory.fromJson(Map<String, dynamic> json) {
    final sitRaw = json['situation']?.toString() ?? 'inGame';
    final situation = WheelCategorySituation.values.firstWhere(
      (e) => e.name == sitRaw,
      orElse: () => WheelCategorySituation.inGame,
    );
    final verbsRaw = json['verbs'];
    final verbs = <String>[];
    if (verbsRaw is List) {
      for (final v in verbsRaw) {
        final s = v.toString().trim();
        if (s.isNotEmpty) verbs.add(s);
        if (verbs.length >= 8) break;
      }
    }
    final name = (json['name']?.toString() ?? 'Category').trim();
    final id = (json['id']?.toString() ?? '').trim();
    return WheelCategory(
      id: id.isEmpty ? _newId() : id,
      name: name.isEmpty ? 'Category' : name.substring(0, name.length.clamp(0, 10)),
      verbKeys: verbs,
      situation: situation,
    );
  }

  static String _newId() =>
      'c${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
}

/// Default hockey categories (labels = verb keys in the catalog).
List<WheelCategory> defaultHockeyWheelCategories({
  List<String> quickVerbKeys = const [],
}) {
  final inGame = quickVerbKeys.take(8).toList(growable: false);
  return [
    WheelCategory(
      id: 'in-game',
      name: 'In-game',
      verbKeys: inGame.isNotEmpty
          ? inGame
          : const [
              'Shoots',
              'Skates',
              'Handles the Puck',
              'Battles',
              'Checks',
              'Faceoff',
              'Passes',
              'Goes to the Net',
            ],
      situation: WheelCategorySituation.inGame,
    ),
    const WheelCategory(
      id: 'goals',
      name: 'Goals',
      verbKeys: [
        'Scores',
        'Celebrates a Goal',
        'Shoots',
        'Goes to the Net',
        'Bench',
        'Dejection',
        'Looks On',
        'Three Stars',
      ],
      situation: WheelCategorySituation.inGame,
    ),
    const WheelCategory(
      id: 'pre',
      name: 'Pre',
      verbKeys: [
        'Warm Ups',
        'Player Introductions',
        'Player Intros',
        'National Anthem',
        'Takes the Ice',
        'Stretching',
        'Hallway',
        'Locker Room',
        'Arrivals',
      ],
      situation: WheelCategorySituation.pre,
    ),
    const WheelCategory(
      id: 'post',
      name: 'Post',
      verbKeys: [
        'Post Game Win',
        'Post Game Loss',
        'Three Stars',
        'Speaks',
        'Walks to the Ice',
        'Looks On',
      ],
      situation: WheelCategorySituation.post,
    ),
    const WheelCategory(
      id: 'goalie',
      name: 'Goalie',
      verbKeys: [
        'Saves',
        'Guards the Net',
        'Stands in Net',
        'Looks On',
        'Celebrates a Goal',
        'Warm Ups',
        'Dejection',
        'Takes the Ice',
      ],
      situation: WheelCategorySituation.goalie,
    ),
  ];
}

/// Default non-hockey: In-game / Pre / Post.
List<WheelCategory> defaultGenericWheelCategories({
  List<String> quickVerbKeys = const [],
}) {
  final inGame = quickVerbKeys.take(8).toList(growable: false);
  return [
    WheelCategory(
      id: 'in-game',
      name: 'In-game',
      verbKeys: inGame,
      situation: WheelCategorySituation.inGame,
    ),
    const WheelCategory(
      id: 'pre',
      name: 'Pre',
      verbKeys: [],
      situation: WheelCategorySituation.pre,
    ),
    const WheelCategory(
      id: 'post',
      name: 'Post',
      verbKeys: [],
      situation: WheelCategorySituation.post,
    ),
  ];
}

bool isHockeySport(String sport) {
  final s = sport.trim().toLowerCase();
  return s.contains('hockey') ||
      s == 'nhl' ||
      s == 'ahl' ||
      s == 'ncaah' ||
      s == 'whl' ||
      s == 'ohl' ||
      s == 'qmjhl';
}

List<WheelCategory> defaultWheelCategoriesForSport(
  String sport, {
  List<String> quickVerbKeys = const [],
}) {
  if (isHockeySport(sport)) {
    return defaultHockeyWheelCategories(quickVerbKeys: quickVerbKeys);
  }
  return defaultGenericWheelCategories(quickVerbKeys: quickVerbKeys);
}

/// Pick the category that should open for [isGoalie] / pre / post.
int wheelCategoryIndexForSituation({
  required List<WheelCategory> categories,
  required bool isGoalie,
  required bool preGame,
  required bool postGame,
}) {
  if (categories.isEmpty) return 0;
  WheelCategorySituation want;
  if (isGoalie) {
    want = WheelCategorySituation.goalie;
  } else if (preGame) {
    want = WheelCategorySituation.pre;
  } else if (postGame) {
    want = WheelCategorySituation.post;
  } else {
    want = WheelCategorySituation.inGame;
  }
  final i = categories.indexWhere((c) => c.situation == want);
  return i >= 0 ? i : 0;
}

List<WheelCategory> decodeWheelCategories(dynamic raw) {
  if (raw is! List) return const [];
  final out = <WheelCategory>[];
  for (final item in raw) {
    if (item is Map<String, dynamic>) {
      out.add(WheelCategory.fromJson(item));
    } else if (item is Map) {
      out.add(WheelCategory.fromJson(Map<String, dynamic>.from(item)));
    }
    if (out.length >= 6) break;
  }
  return out;
}

List<Map<String, dynamic>> encodeWheelCategories(List<WheelCategory> cats) => [
      for (final c in cats.take(6)) c.toJson(),
    ];
