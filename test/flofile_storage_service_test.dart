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

    test('date-only when both teams empty', () {
      expect(
        FloFileStorage.gameFolderName(
          date: DateTime(2026, 4, 1),
          homeTeam: '',
          awayTeam: '',
        ),
        '2026-04-01',
      );
    });
  });

  group('FloFileStorage.parseGameFolderName', () {
    test('home before away in storage', () {
      final parsed = FloFileStorage.parseGameFolderName(
        '2026-11-30 Toronto Raptors vs Boston Celtics',
      );
      expect(parsed.dateStamp, '2026-11-30');
      expect(parsed.homeTeam, 'Toronto Raptors');
      expect(parsed.awayTeam, 'Boston Celtics');
    });

    test('single team is home', () {
      final parsed = FloFileStorage.parseGameFolderName('2026-01-05 Leafs');
      expect(parsed.dateStamp, '2026-01-05');
      expect(parsed.homeTeam, 'Leafs');
      expect(parsed.awayTeam, isNull);
    });
  });
}
