import '../models/chess_game.dart';
import 'chesscom_service.dart';
import 'lichess_service.dart';

class GameFetchReport {
  const GameFetchReport({
    required this.games,
    required this.errors,
  });

  final List<ChessGameSummary> games;
  final List<String> errors;
}

/// Coordinates fetching, merging, chronological sorting, and filtering of games.
class GameRepository {
  GameRepository({
    LichessService? lichessService,
    ChessComService? chessComService,
  }) : _lichess = lichessService ?? LichessService(),
       _chessCom = chessComService ?? ChessComService();

  final LichessService _lichess;
  final ChessComService _chessCom;

  Future<GameFetchReport> fetchAllGames({
    ConnectedAccount? lichess,
    ConnectedAccount? chessCom,
    int maxPerPlatform = 100,
  }) async {
    final results = <ChessGameSummary>[];
    final errors = <String>[];

    final futures = <Future<void>>[];

    if (lichess != null) {
      futures.add(() async {
        try {
          final lichessGames = await _lichess.fetchGames(
            lichess,
            maxGames: maxPerPlatform,
          );
          results.addAll(lichessGames);
        } catch (e) {
          errors.add('Lichess: $e');
        }
      }());
    }

    if (chessCom != null) {
      futures.add(() async {
        try {
          final ccGames = await _chessCom.fetchGames(
            chessCom,
            maxGames: maxPerPlatform,
          );
          results.addAll(ccGames);
        } catch (e) {
          errors.add('Chess.com: $e');
        }
      }());
    }

    await Future.wait(futures);

    final deduped = <String, ChessGameSummary>{};
    for (final g in results) {
      deduped[g.uniqueKey] = g;
    }

    final sorted = deduped.values.toList()
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));

    return GameFetchReport(games: sorted, errors: errors);
  }

  /// Filters games by selected time controls and/or platform while preserving
  /// chronological order.
  static List<ChessGameSummary> filterAndSort(
    List<ChessGameSummary> games, {
    Set<TimeControlCategory> categories = const {},
    GamePlatform? platform,
    bool newestFirst = true,
  }) {
    final filtered = games.where((game) {
      if (platform != null && game.platform != platform) return false;
      if (categories.isNotEmpty &&
          !categories.contains(game.timeControlCategory)) {
        return false;
      }
      return true;
    }).toList();

    filtered.sort(
      (a, b) => newestFirst
          ? b.playedAt.compareTo(a.playedAt)
          : a.playedAt.compareTo(b.playedAt),
    );
    return filtered;
  }
}
