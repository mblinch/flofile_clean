import '../../../services/mlb_api_service.dart';

/// One coaching-staff row for Caption v2 roster UIs.
class StaffLine {
  const StaffLine({
    required this.key,
    required this.title,
    required this.name,
  });

  /// Firestore / API key (`headCoach`, `pitchingCoach`, …).
  final String key;

  /// UI title (`Manager`, `Head Coach`, `Pitching Coach`, …).
  final String title;

  /// Person's full name.
  final String name;

  /// Keyboard Fire–compatible selection token (`John Schneider Manager`).
  String get syntheticDisplayName => '$name $title';

  String get playerId => 'staff:$key';

  /// Chip bottom label (MGR / HC / PIC / …).
  String get roleAbbrev {
    final lower = title.toLowerCase().trim();
    if (lower == 'manager') return 'MGR';
    if (lower == 'head coach') return 'HC';
    if (lower == 'pitching coach') return 'PIC';
    if (lower == 'first base coach') return '1BC';
    if (lower == 'third base coach') return '3BC';
    if (lower == 'hitting coach') return 'HIT';
    if (lower == 'bench coach') return 'BNC';
    if (lower == 'bullpen coach') return 'BPC';
    final words = title.split(RegExp(r'\s+'));
    if (words.length >= 2) {
      return words
          .where((w) => w.isNotEmpty)
          .map((w) => w[0].toUpperCase())
          .join();
    }
    return title.substring(0, title.length.clamp(0, 3)).toUpperCase();
  }

  /// Caption role phrase (`manager`, `head coach`, …).
  String get rolePhrase {
    switch (title) {
      case 'Head Coach':
        return 'head coach';
      case 'Pitching Coach':
        return 'pitching coach';
      case 'First Base Coach':
        return 'first base coach';
      case 'Third Base Coach':
        return 'third base coach';
      case 'Manager':
        return 'manager';
      default:
        return title.toLowerCase();
    }
  }

  String get shortLastName {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return name;
    final last = parts.length == 1 ? parts.first : parts.last;
    return last.split(RegExp(r'\s+')).first;
  }

  Player toSyntheticPlayer() {
    final first = name.trim().split(RegExp(r'\s+')).first;
    return Player(
      fullName: name.trim(),
      firstName: first.isEmpty ? name.trim() : first,
      jerseyNumber: null,
      displayName: syntheticDisplayName,
      playerId: playerId,
      position: roleAbbrev,
    );
  }

  static bool isStaffPlayer(Player player) {
    final id = player.playerId?.trim() ?? '';
    return id.startsWith('staff:');
  }

  /// Builds display lines from [ApiManager.fetchTeamStaff] map.
  static List<StaffLine> fromStaffMap(
    Map<String, String?> staff,
    String sport,
  ) {
    final out = <StaffLine>[];
    void push(String title, String key) {
      final n = (staff[key] ?? '').trim();
      if (n.isEmpty) return;
      out.add(StaffLine(key: key, title: title, name: n));
    }

    final headTitle =
        (sport == 'baseball' || sport == 'soccer') ? 'Manager' : 'Head Coach';
    push(headTitle, 'headCoach');
    if (sport == 'baseball') {
      push('Pitching Coach', 'pitchingCoach');
      push('First Base Coach', 'firstBaseCoach');
      push('Third Base Coach', 'thirdBaseCoach');
    }
    return out;
  }
}
