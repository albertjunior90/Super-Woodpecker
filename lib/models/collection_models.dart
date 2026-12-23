import 'chess_game.dart';

/// A user-curated ordered collection of games for Woodpecker-style error review.
class GameCollection {
  const GameCollection({
    required this.id,
    required this.name,
    required this.games,
    this.currentGameIndex = 0,
    this.currentMistakeIndex = 0,
    this.completedCycles = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final List<ChessGameSummary> games;

  /// 0-based index in [games] where the user left off reviewing errors.
  final int currentGameIndex;

  /// 0-based mistake cursor within the game at [currentGameIndex].
  final int currentMistakeIndex;

  /// Number of times the user has completed error review for all games in this collection.
  final int completedCycles;

  final DateTime createdAt;
  final DateTime updatedAt;

  bool containsGame(String gameUniqueKey) =>
      games.any((g) => g.uniqueKey == gameUniqueKey);

  int get safeCurrentGameIndex {
    if (games.isEmpty) return 0;
    return currentGameIndex.clamp(0, games.length - 1);
  }

  ChessGameSummary? get currentGame {
    if (games.isEmpty) return null;
    return games[safeCurrentGameIndex];
  }

  GameCollection copyWith({
    String? name,
    List<ChessGameSummary>? games,
    int? currentGameIndex,
    int? currentMistakeIndex,
    int? completedCycles,
    DateTime? updatedAt,
  }) {
    final nextGames = games ?? this.games;
    final clampedGameIndex = nextGames.isEmpty
        ? 0
        : (currentGameIndex ?? this.currentGameIndex).clamp(
            0,
            nextGames.length - 1,
          );
    return GameCollection(
      id: id,
      name: name ?? this.name,
      games: List.unmodifiable(nextGames),
      currentGameIndex: clampedGameIndex,
      currentMistakeIndex: nextGames.isEmpty
          ? 0
          : (currentMistakeIndex ?? this.currentMistakeIndex).clamp(0, 10000),
      completedCycles: (completedCycles ?? this.completedCycles).clamp(
        0,
        1000000,
      ),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'games': games.map((g) => g.toJson()).toList(growable: false),
    'currentGameIndex': safeCurrentGameIndex,
    'currentMistakeIndex': currentMistakeIndex,
    'completedCycles': completedCycles,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  factory GameCollection.fromJson(Map<String, dynamic> json) {
    final games = (json['games'] as List<dynamic>)
        .map((e) => ChessGameSummary.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
    final rawGameIdx = (json['currentGameIndex'] as num?)?.toInt() ?? 0;
    final clampedGameIdx = games.isEmpty
        ? 0
        : rawGameIdx.clamp(0, games.length - 1);
    return GameCollection(
      id: json['id'] as String,
      name: json['name'] as String,
      games: List.unmodifiable(games),
      currentGameIndex: clampedGameIdx,
      currentMistakeIndex:
          ((json['currentMistakeIndex'] as num?)?.toInt() ?? 0).clamp(0, 10000),
      completedCycles: ((json['completedCycles'] as num?)?.toInt() ?? 0).clamp(
        0,
        1000000,
      ),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }
}
