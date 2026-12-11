import 'package:quick_cap/screens/caption_v2/data/headline_teams.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const nhl = [
    'Florida Panthers',
    'Toronto Maple Leafs',
    'New York Rangers',
    'New York Islanders',
  ];

  test('Getty headline: away v home', () {
    expect(
      teamsFromHeadline('Florida Panthers v Toronto Maple Leafs', nhl),
      ('Florida Panthers', 'Toronto Maple Leafs'),
    );
  });

  test('AP style nicknames with at', () {
    expect(
      teamsFromHeadline('Panthers at Maple Leafs', nhl),
      ('Florida Panthers', 'Toronto Maple Leafs'),
    );
  });

  test('vs. and case', () {
    expect(
      teamsFromHeadline('new york rangers VS. Florida Panthers', nhl),
      ('New York Rangers', 'Florida Panthers'),
    );
  });

  test('unknown team, same team, or no matchup → null', () {
    expect(teamsFromHeadline('Panthers v Bruins', nhl), isNull);
    expect(teamsFromHeadline('Panthers v Florida Panthers', nhl), isNull);
    expect(teamsFromHeadline('Morning skate', nhl), isNull);
    expect(teamsFromHeadline('', nhl), isNull);
  });
}
