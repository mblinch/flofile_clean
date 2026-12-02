import '../config/tank01_config.dart';
import 'admin_service.dart';
import 'mlb_api_service.dart'; // TeamInfo, Player
import 'nhl_api_service.dart';
import 'nba_api_service.dart';
import 'wnba_api_service.dart';
import 'mls_api_service.dart';
import 'preferences_service.dart';
import 'roster_firestore_service.dart';

/// Routes team and roster requests by sport.
///
/// Default for all users: Tank01-populated Firestore (`sports_tank01/...`).
/// Admins may opt into official league APIs (`sports/...` + MLB/NHL/ESPN).
/// Soccer has no Tank01 product and always uses ESPN MLS.
class ApiManager {
  final MlbApiService _mlbService = MlbApiService();
  final NhlApiService _nhlService = NhlApiService();
  final NbaApiService _nbaService = NbaApiService();
  final WnbaApiService _wnbaService = WnbaApiService();
  final MlsApiService _mlsService = MlsApiService();

  String _currentSport = 'baseball';

  String get currentSport => _currentSport;
  /// Display name of the API used for the current sport.
  String get currentApi => _apiDisplayName();

  void setApi(String api) {
    print('API Manager: API hint $api (sport $_currentSport determines source)');
  }

  void setSport(String sport) {
    _currentSport = sport.toLowerCase();
    print('API Manager: Switched to $_currentSport mode using ${_apiDisplayName()}');
  }

  /// True only when an admin explicitly opts into league APIs.
  Future<bool> _useOfficialLeagueApis() async {
    try {
      final isAdmin = await AdminService.isCurrentUserAdmin();
      if (!isAdmin) return false;
      final prefs = await PreferencesService.getInstance();
      return await prefs.getUseOfficialLeagueApis();
    } catch (_) {
      return false;
    }
  }

  /// Default path: Tank01 Firebase for supported sports (everyone).
  Future<bool> _useTank01Firebase() async {
    if (!tank01SupportsSport(_currentSport)) return false;
    return !(await _useOfficialLeagueApis());
  }

  String _apiDisplayName({bool tank01Firebase = false, bool official = false}) {
    if (official) {
      switch (_currentSport) {
        case 'baseball':
          return 'MLB API';
        case 'hockey':
          return 'NHL API';
        case 'basketball':
          return 'ESPN NBA API';
        case 'wnba':
          return 'ESPN WNBA API';
        case 'soccer':
          return 'MLS (ESPN)';
        default:
          return 'ESPN NBA API';
      }
    }
    if (tank01Firebase) {
      switch (_currentSport) {
        case 'baseball':
          return 'Tank01 Firebase (MLB)';
        case 'hockey':
          return 'Tank01 Firebase (NHL)';
        case 'basketball':
          return 'Tank01 Firebase (NBA)';
        case 'wnba':
          return 'Tank01 Firebase (WNBA)';
        default:
          return 'Tank01 Firebase';
      }
    }
    return _apiDisplayName(official: true);
  }

  /// Fetches all teams for the current sport.
  Future<List<TeamInfo>> fetchTeams() async {
    final tank01Fb = await _useTank01Firebase();
    print(
        'API Manager: Fetching $_currentSport teams from ${_apiDisplayName(tank01Firebase: tank01Fb, official: !tank01Fb)}');
    try {
      if (tank01Fb) {
        final teams = await RosterFirestoreService.listTeams(
          sportId: _currentSport,
          rootCollection: RosterFirestoreService.tank01RootCollection,
        );
        if (teams.isNotEmpty) return teams;
        throw Exception(
          'sports_tank01/$_currentSport has no teams yet — run Tank01 sync',
        );
      }
      switch (_currentSport) {
        case 'baseball':
          return await _mlbService.fetchAllTeams();
        case 'hockey':
          return await _nhlService.fetchAllTeams();
        case 'basketball':
          return await _nbaService.fetchAllTeams();
        case 'wnba':
          return await _wnbaService.fetchAllTeams();
        case 'soccer':
          return await _mlsService.fetchAllTeams();
        default:
          return await _nbaService.fetchAllTeams();
      }
    } catch (e) {
      print('API Manager: Error fetching teams: $e');
      rethrow;
    }
  }

  /// Fetches the roster for [teamName] in the current sport.
  Future<List<Player>> fetchTeamRoster(String teamName) async {
    final tank01Fb = await _useTank01Firebase();
    print(
        'API Manager: Fetching $_currentSport roster for "$teamName" from ${_apiDisplayName(tank01Firebase: tank01Fb, official: !tank01Fb)}');
    try {
      if (tank01Fb) {
        final teamId = await RosterFirestoreService.findTeamIdByDisplayName(
          sportId: _currentSport,
          teamName: teamName,
          rootCollection: RosterFirestoreService.tank01RootCollection,
        );
        if (teamId == null) {
          throw Exception(
            'Team "$teamName" not found in sports_tank01/$_currentSport',
          );
        }
        final cached = await _readRosterFromFirestoreIfAvailable(
          _currentSport,
          teamId,
          rootCollection: RosterFirestoreService.tank01RootCollection,
        );
        if (cached != null) {
          print(
              'API Manager: Loaded ${cached.length} players from sports_tank01 for "$teamName"');
          return cached;
        }
        throw Exception(
          'No roster in sports_tank01 for "$teamName" ($teamId) — wait for Tank01 sync',
        );
      }

      switch (_currentSport) {
        case 'baseball':
          final team = await _mlbService.findTeamByName(teamName);
          if (team == null) throw Exception('MLB team not found: "$teamName"');
          final cached =
              await _readRosterFromFirestoreIfAvailable('baseball', team.id);
          if (cached != null) return cached;
          final roster = await _mlbService.fetchTeamRoster(team.id);
          Map<String, String?> staff = {
            'headCoach': null,
            'pitchingCoach': null,
            'firstBaseCoach': null,
            'thirdBaseCoach': null,
          };
          try {
            staff = await _mlbService.fetchKeyStaffByTeamId(team.id);
          } catch (_) {}
          await _maybeSyncRosterToFirestore(
            'baseball',
            team.id,
            roster,
            teamDisplayName: team.name,
            headCoach: staff['headCoach'],
            pitchingCoach: staff['pitchingCoach'],
            firstBaseCoach: staff['firstBaseCoach'],
            thirdBaseCoach: staff['thirdBaseCoach'],
          );
          return roster;
        case 'hockey':
          final nhlTeam = await _nhlService.findTeamByName(teamName);
          if (nhlTeam == null) {
            throw Exception('NHL team not found: "$teamName"');
          }
          final cached =
              await _readRosterFromFirestoreIfAvailable('hockey', nhlTeam.id);
          if (cached != null) return cached;
          final roster = await _nhlService.fetchTeamRoster(nhlTeam.id);
          final headCoach = await _nhlService.fetchHeadCoachByTeamName(teamName);
          await _maybeSyncRosterToFirestore(
            'hockey',
            nhlTeam.id,
            roster,
            teamDisplayName: teamName,
            headCoach: headCoach,
          );
          return roster;
        case 'basketball':
          final nbaTeam = await _nbaService.findTeamByName(teamName);
          if (nbaTeam == null) {
            throw Exception('NBA team not found: "$teamName"');
          }
          final cached = await _readRosterFromFirestoreIfAvailable(
            'basketball',
            nbaTeam.id,
          );
          if (cached != null) return cached;
          final nbaRoster =
              await _nbaService.fetchRosterWithHeadCoachByTeamId(nbaTeam.id);
          await _maybeSyncRosterToFirestore(
            'basketball',
            nbaTeam.id,
            nbaRoster.players,
            teamDisplayName: teamName,
            headCoach: nbaRoster.headCoach,
          );
          return nbaRoster.players;
        case 'wnba':
          final wnbaTeam = await _wnbaService.findTeamByName(teamName);
          if (wnbaTeam == null) {
            throw Exception('WNBA team not found: "$teamName"');
          }
          final wnbaCached = await _readRosterFromFirestoreIfAvailable(
            'wnba',
            wnbaTeam.id,
          );
          if (wnbaCached != null) return wnbaCached;
          final wnbaRoster =
              await _wnbaService.fetchRosterWithHeadCoachByTeamId(wnbaTeam.id);
          await _maybeSyncRosterToFirestore(
            'wnba',
            wnbaTeam.id,
            wnbaRoster.players,
            teamDisplayName: teamName,
            headCoach: wnbaRoster.headCoach,
          );
          return wnbaRoster.players;
        case 'soccer':
          final mlsTeam = await _mlsService.findTeamByName(teamName);
          if (mlsTeam == null) {
            throw Exception('MLS team not found: "$teamName"');
          }
          final cached =
              await _readRosterFromFirestoreIfAvailable('soccer', mlsTeam.id);
          if (cached != null) return cached;
          final roster = await _mlsService.fetchRosterByTeamId(mlsTeam.id);
          await _maybeSyncRosterToFirestore(
            'soccer',
            mlsTeam.id,
            roster,
            teamDisplayName: teamName,
          );
          return roster;
        default:
          final nbaTeam = await _nbaService.findTeamByName(teamName);
          if (nbaTeam == null) {
            throw Exception('NBA team not found: "$teamName"');
          }
          final cached = await _readRosterFromFirestoreIfAvailable(
            'basketball',
            nbaTeam.id,
          );
          if (cached != null) return cached;
          final nbaRoster =
              await _nbaService.fetchRosterWithHeadCoachByTeamId(nbaTeam.id);
          await _maybeSyncRosterToFirestore(
            'basketball',
            nbaTeam.id,
            nbaRoster.players,
            teamDisplayName: teamName,
            headCoach: nbaRoster.headCoach,
          );
          return nbaRoster.players;
      }
    } catch (e) {
      print('API Manager: Error fetching roster: $e');
      rethrow;
    }
  }

  /// Returns Firestore roster when available; null means "fallback to API".
  Future<List<Player>?> _readRosterFromFirestoreIfAvailable(
    String sportId,
    String teamId, {
    String rootCollection = RosterFirestoreService.leagueRootCollection,
  }) async {
    if (!RosterFirestoreService.isAvailable) return null;
    try {
      final players = await RosterFirestoreService.readTeamPlayers(
        sportId: sportId,
        teamId: teamId,
        rootCollection: rootCollection,
      );
      if (players.isEmpty) return null;
      print(
          'API Manager: Loaded ${players.length} players for $rootCollection/$sportId/$teamId from Firestore');
      return players;
    } catch (e) {
      print(
          'API Manager: Firestore roster read failed for $rootCollection/$sportId/$teamId: $e');
      return null;
    }
  }

  /// Writes the latest roster to Firestore when Firebase is initialized (best-effort).
  /// Coach fields: baseball uses all four MLB roles; basketball/hockey use [headCoach] only.
  Future<void> _maybeSyncRosterToFirestore(
    String sportId,
    String teamId,
    List<Player> roster, {
    String? teamDisplayName,
    String? headCoach,
    String? pitchingCoach,
    String? firstBaseCoach,
    String? thirdBaseCoach,
  }) async {
    if (!RosterFirestoreService.isAvailable) return;
    try {
      await RosterFirestoreService.writeTeamPlayers(
        sportId: sportId,
        teamId: teamId,
        players: roster,
        teamDisplayName: teamDisplayName,
      );
      final hasStaff = [
        headCoach,
        pitchingCoach,
        firstBaseCoach,
        thirdBaseCoach,
      ].any((s) => (s?.trim().isNotEmpty ?? false));
      if (hasStaff) {
        await RosterFirestoreService.writeTeamCoachStaff(
          sportId: sportId,
          teamId: teamId,
          headCoach: headCoach,
          pitchingCoach: pitchingCoach,
          firstBaseCoach: firstBaseCoach,
          thirdBaseCoach: thirdBaseCoach,
        );
      }
    } catch (e) {
      print('API Manager: Firestore roster sync failed: $e');
    }
  }

  String getApiDisplayName() => _apiDisplayName();

  bool get isConnected => true;

  /// Home stadium / arena for [teamName].
  ///
  /// Prefers `sports_tank01` team docs (league-API venues written by Tank01
  /// sync). Falls back to live league APIs when available.
  Future<String?> fetchVenueForTeam(String teamName) async {
    try {
      if (await _useTank01Firebase()) {
        final teams = await RosterFirestoreService.listTeams(
          sportId: _currentSport,
          rootCollection: RosterFirestoreService.tank01RootCollection,
        );
        final hit = _matchTeam(teams, teamName);
        final venue = hit?.venueName?.trim();
        if (venue != null && venue.isNotEmpty) return venue;
      }
      final team = await findTeamByName(teamName);
      final venue = team?.venueName?.trim();
      if (venue != null && venue.isNotEmpty) return venue;
    } catch (e) {
      print('API Manager: fetchVenueForTeam failed: $e');
    }
    return null;
  }

  /// Returns [TeamInfo] (id, name, locationName, venueName) for [teamName].
  Future<TeamInfo?> findTeamByName(String teamName) async {
    try {
      if (await _useTank01Firebase()) {
        final teams = await RosterFirestoreService.listTeams(
          sportId: _currentSport,
          rootCollection: RosterFirestoreService.tank01RootCollection,
        );
        final hit = _matchTeam(teams, teamName);
        if (hit != null) return hit;
      }
      switch (_currentSport) {
        case 'baseball':
          return await _mlbService.findTeamByName(teamName);
        case 'hockey':
          return await _nhlService.findTeamByName(teamName);
        case 'basketball':
          return await _nbaService.findTeamByName(teamName);
        case 'wnba':
          return await _wnbaService.findTeamByName(teamName);
        case 'soccer':
          return await _mlsService.findTeamByName(teamName);
        default:
          return await _nbaService.findTeamByName(teamName);
      }
    } catch (e) {
      print('API Manager: findTeamByName failed: $e');
      return null;
    }
  }

  TeamInfo? _matchTeam(List<TeamInfo> teams, String teamName) {
    final q = teamName.toLowerCase().trim();
    if (q.isEmpty) return null;
    for (final t in teams) {
      final name = t.name.toLowerCase().trim();
      final id = t.id.toLowerCase().trim();
      if (name == q || id == q) return t;
    }
    for (final t in teams) {
      final name = t.name.toLowerCase().trim();
      if (q.contains(name) || name.contains(q)) return t;
    }
    return null;
  }

  Future<String?> fetchVenueForGame(
      String homeTeam, String awayTeam, DateTime gameDate) async {
    if (_currentSport != 'baseball') return null;
    return null;
  }

  /// Fetch key staff names for a team. Keys may be null depending on sport/API.
  ///
  /// Prefers weekly-synced Firestore coach fields (`sports_tank01` then `sports`),
  /// then falls back to live MLB / ESPN.
  /// - baseball: headCoach(manager), pitchingCoach, firstBaseCoach, thirdBaseCoach
  /// - basketball/wnba/hockey: headCoach
  /// - soccer: headCoach (UI labels Manager)
  Future<Map<String, String?>> fetchTeamStaff(String teamName) async {
    final empty = <String, String?>{
      'headCoach': null,
      'pitchingCoach': null,
      'firstBaseCoach': null,
      'thirdBaseCoach': null,
    };
    try {
      final preferTank01 = await _useTank01Firebase();
      final cached = await RosterFirestoreService.readTeamCoachStaffByDisplayName(
        sportId: _currentSport,
        teamName: teamName,
        rootCollection: preferTank01
            ? RosterFirestoreService.tank01RootCollection
            : RosterFirestoreService.leagueRootCollection,
      );
      if (cached != null) {
        final hasAny =
            cached.values.any((v) => (v?.trim().isNotEmpty ?? false));
        if (hasAny) return {...empty, ...cached};
      }
    } catch (e) {
      print('API Manager: Firestore staff read failed for "$teamName": $e');
    }

    switch (_currentSport) {
      case 'baseball':
        return await _mlbService.fetchKeyStaffByTeamName(teamName);
      case 'basketball':
        return {
          'headCoach': await _nbaService.fetchHeadCoachByTeamName(teamName),
          'pitchingCoach': null,
          'firstBaseCoach': null,
          'thirdBaseCoach': null,
        };
      case 'wnba':
        return {
          'headCoach': await _wnbaService.fetchHeadCoachByTeamName(teamName),
          'pitchingCoach': null,
          'firstBaseCoach': null,
          'thirdBaseCoach': null,
        };
      case 'hockey':
        return {
          'headCoach': await _nhlService.fetchHeadCoachByTeamName(teamName),
          'pitchingCoach': null,
          'firstBaseCoach': null,
          'thirdBaseCoach': null,
        };
      case 'soccer':
        return {
          'headCoach': await _mlsService.fetchHeadCoachByTeamName(teamName),
          'pitchingCoach': null,
          'firstBaseCoach': null,
          'thirdBaseCoach': null,
        };
      default:
        return empty;
    }
  }

  String getConnectionStatusMessage() => 'Connected to ${_apiDisplayName()}';
}
