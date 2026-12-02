import 'package:quick_cap/services/flofile_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FloFileStorage.gameFolderName', () {
    test('date-first matchup sorts lexicographically', () {
      expect(
        FloFileStorage.gameFolderName(
          date: DateTime(2026, 11, 30),
          homeTeam: 'Toronto Raptors',
          awayTeam: 'Boston Celtics',
        ),
        '2026-11-30 Toronto Raptors vs Boston Celtics',
      );
    });

    test('single team omits vs', () {
      expect(
        FloFileStorage.gameFolderName(
          date: DateTime(2026, 1, 5),
          homeTeam: 'Leafs',
        ),
        '2026-01-05 Leafs',
      );
    });

    test('strips path-breaking characters', () {
      expect(
        FloFileStorage.gameFolderName(
          date: DateTime(2026, 3, 9),
          homeTeam: 'St. Louis/Blues',
          awayTeam: 'A:B*C?',
        ),
        '2026-03-09 St. Louis Blues vs A B C',
      );
    });
  });
}
