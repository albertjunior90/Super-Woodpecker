import 'chess_game.dart';

/// User-selected configuration for Maia-3 + Stockfish 19 review.
class AnalysisConfig {
  const AnalysisConfig({
    this.maiaElo = 2200,
    this.coveragePercent = 70.0,
    this.stockfishDepth = 14,
  });

  /// Maia bot rating between 600 and 2600.
  final int maiaElo;

  /// Cumulative probability threshold (1..100%) for candidate moves from Maia.
  final double coveragePercent;

  /// Search depth used by Stockfish 19 to evaluate deviations.
  final int stockfishDepth;

  AnalysisConfig copyWith({
    int? maiaElo,
    double? coveragePercent,
    int? stockfishDepth,
  }) {
    return AnalysisConfig(
      maiaElo: maiaElo ?? this.maiaElo,
      coveragePercent: coveragePercent ?? this.coveragePercent,
      stockfishDepth: stockfishDepth ?? this.stockfishDepth,
    );
  }

  Map<String, dynamic> toJson() => {
    'maiaElo': maiaElo,
    'coveragePercent': coveragePercent,
    'stockfishDepth': stockfishDepth,
  };

  factory AnalysisConfig.fromJson(Map<String, dynamic> json) {
    return AnalysisConfig(
      maiaElo: (json['maiaElo'] as num?)?.toInt() ?? 2200,
      coveragePercent: (json['coveragePercent'] as num?)?.toDouble() ?? 70.0,
      stockfishDepth: (json['stockfishDepth'] as num?)?.toInt() ?? 14,
    );
  }
}

/// Stockfish evaluation normalized from the side-to-move's perspective.
class StockfishScore {
  const StockfishScore({this.cp, this.mate});

  /// Centipawn evaluation from the moving player's perspective.
  final int? cp;

  /// Mate in N moves from the moving player's perspective (positive = winning).
  final int? mate;

  /// Comparable integer score where higher is always better for the mover.
  int get comparableValue {
    if (mate != null) {
      if (mate! > 0) return 100000 - mate! * 100;
      if (mate! < 0) return -100000 - mate! * 100;
      return 0;
    }
    return cp ?? 0;
  }

  String get displayLabel {
    if (mate != null) {
      return mate! > 0 ? '#$mate' : '-#${mate!.abs()}';
    }
    final pawns = (cp ?? 0) / 100.0;
    final sign = pawns > 0 ? '+' : '';
    return '$sign${pawns.toStringAsFixed(2)}';
  }

  Map<String, dynamic> toJson() => {'cp': cp, 'mate': mate};

  factory StockfishScore.fromJson(Map<String, dynamic> json) {
    return StockfishScore(
      cp: (json['cp'] as num?)?.toInt(),
      mate: (json['mate'] as num?)?.toInt(),
    );
  }
}

/// One principal variation line returned by Stockfish for a board position.
class StockfishEngineLine {
  const StockfishEngineLine({
    required this.multiPv,
    required this.depth,
    required this.score,
    required this.pvUci,
  });

  final int multiPv;
  final int depth;

  /// Evaluation from the side-to-move's perspective.
  final StockfishScore score;

  /// Sequence of UCI moves in the principal variation.
  final List<String> pvUci;
}

/// One candidate move proposed by Maia-3, optionally enriched with Stockfish eval.
class MaiaMoveCandidate {
  const MaiaMoveCandidate({
    required this.uci,
    required this.san,
    required this.probability,
    required this.cumulativeProbability,
    this.stockfishScore,
  });

  final String uci;
  final String san;
  final double probability;
  final double cumulativeProbability;
  final StockfishScore? stockfishScore;

  MaiaMoveCandidate copyWith({StockfishScore? stockfishScore}) {
    return MaiaMoveCandidate(
      uci: uci,
      san: san,
      probability: probability,
      cumulativeProbability: cumulativeProbability,
      stockfishScore: stockfishScore ?? this.stockfishScore,
    );
  }

  Map<String, dynamic> toJson() => {
    'uci': uci,
    'san': san,
    'probability': probability,
    'cumulativeProbability': cumulativeProbability,
    if (stockfishScore != null) 'stockfishScore': stockfishScore!.toJson(),
  };

  factory MaiaMoveCandidate.fromJson(Map<String, dynamic> json) {
    final sfJson = json['stockfishScore'] as Map<String, dynamic>?;
    return MaiaMoveCandidate(
      uci: json['uci'] as String,
      san: json['san'] as String,
      probability: (json['probability'] as num).toDouble(),
      cumulativeProbability: (json['cumulativeProbability'] as num).toDouble(),
      stockfishScore: sfJson != null ? StockfishScore.fromJson(sfJson) : null,
    );
  }
}

/// Analysis data for a single ply of the game.
class AnalyzedMove {
  const AnalyzedMove({
    required this.ply,
    required this.moveNumber,
    required this.side,
    required this.fenBefore,
    required this.fenAfter,
    required this.playedUci,
    required this.playedSan,
    required this.playedProbability,
    required this.isWithinMaiaPercentage,
    required this.maiaCandidatesInPercentage,
    required this.allTopMaiaCandidates,
    required this.isMistake,
    this.playedStockfishScore,
    this.worstCandidateStockfishScore,
    this.bestCandidateStockfishScore,
    this.bestCandidateUci,
    this.bestCandidateSan,
    this.cpLossVsWorstMaia,
    this.cpLossVsBestMaia,
    this.stockfishBestScore,
    this.stockfishBestUci,
    this.stockfishBestSan,
    this.cpLossVsStockfishBest,
  });

  final int ply; // 1-based ply
  final int moveNumber;
  final ChessSide side;
  final String fenBefore;
  final String fenAfter;
  final String playedUci;
  final String playedSan;
  final double playedProbability;

  /// True if [playedUci] is inside the user-selected Maia probability coverage.
  final bool isWithinMaiaPercentage;

  /// Moves proposed by Maia up to the user's chosen percentage threshold.
  final List<MaiaMoveCandidate> maiaCandidatesInPercentage;

  /// Top moves proposed by Maia regardless of threshold (for display).
  final List<MaiaMoveCandidate> allTopMaiaCandidates;

  /// True iff [isWithinMaiaPercentage] is false, at least one candidate in
  /// [maiaCandidatesInPercentage] exceeds [playedUci] by more than 1 pawn
  /// (> 100cp) under Stockfish 19, and [playedUci] does not evaluate > +3.00.
  final bool isMistake;

  final StockfishScore? playedStockfishScore;
  final StockfishScore? worstCandidateStockfishScore;
  final StockfishScore? bestCandidateStockfishScore;
  final String? bestCandidateUci;
  final String? bestCandidateSan;
  final int? cpLossVsWorstMaia;
  final int? cpLossVsBestMaia;
  final StockfishScore? stockfishBestScore;
  final String? stockfishBestUci;
  final String? stockfishBestSan;
  final int? cpLossVsStockfishBest;

  Map<String, dynamic> toJson() => {
    'ply': ply,
    'moveNumber': moveNumber,
    'side': side.name,
    'fenBefore': fenBefore,
    'fenAfter': fenAfter,
    'playedUci': playedUci,
    'playedSan': playedSan,
    'playedProbability': playedProbability,
    'isWithinMaiaPercentage': isWithinMaiaPercentage,
    'maiaCandidatesInPercentage': maiaCandidatesInPercentage
        .map((c) => c.toJson())
        .toList(growable: false),
    'allTopMaiaCandidates': allTopMaiaCandidates
        .map((c) => c.toJson())
        .toList(growable: false),
    'isMistake': isMistake,
    if (playedStockfishScore != null)
      'playedStockfishScore': playedStockfishScore!.toJson(),
    if (worstCandidateStockfishScore != null)
      'worstCandidateStockfishScore': worstCandidateStockfishScore!.toJson(),
    if (bestCandidateStockfishScore != null)
      'bestCandidateStockfishScore': bestCandidateStockfishScore!.toJson(),
    if (bestCandidateUci != null) 'bestCandidateUci': bestCandidateUci,
    if (bestCandidateSan != null) 'bestCandidateSan': bestCandidateSan,
    if (cpLossVsWorstMaia != null) 'cpLossVsWorstMaia': cpLossVsWorstMaia,
    if (cpLossVsBestMaia != null) 'cpLossVsBestMaia': cpLossVsBestMaia,
    if (stockfishBestScore != null)
      'stockfishBestScore': stockfishBestScore!.toJson(),
    if (stockfishBestUci != null) 'stockfishBestUci': stockfishBestUci,
    if (stockfishBestSan != null) 'stockfishBestSan': stockfishBestSan,
    if (cpLossVsStockfishBest != null)
      'cpLossVsStockfishBest': cpLossVsStockfishBest,
  };

  factory AnalyzedMove.fromJson(Map<String, dynamic> json) {
    StockfishScore? parseScore(String key) {
      final raw = json[key] as Map<String, dynamic>?;
      return raw != null ? StockfishScore.fromJson(raw) : null;
    }

    return AnalyzedMove(
      ply: (json['ply'] as num).toInt(),
      moveNumber: (json['moveNumber'] as num).toInt(),
      side: ChessSide.values.byName(json['side'] as String),
      fenBefore: json['fenBefore'] as String,
      fenAfter: json['fenAfter'] as String,
      playedUci: json['playedUci'] as String,
      playedSan: json['playedSan'] as String,
      playedProbability: (json['playedProbability'] as num).toDouble(),
      isWithinMaiaPercentage: json['isWithinMaiaPercentage'] as bool,
      maiaCandidatesInPercentage:
          (json['maiaCandidatesInPercentage'] as List<dynamic>)
              .map((e) => MaiaMoveCandidate.fromJson(e as Map<String, dynamic>))
              .toList(growable: false),
      allTopMaiaCandidates: (json['allTopMaiaCandidates'] as List<dynamic>)
          .map((e) => MaiaMoveCandidate.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      isMistake: json['isMistake'] as bool,
      playedStockfishScore: parseScore('playedStockfishScore'),
      worstCandidateStockfishScore: parseScore('worstCandidateStockfishScore'),
      bestCandidateStockfishScore: parseScore('bestCandidateStockfishScore'),
      bestCandidateUci: json['bestCandidateUci'] as String?,
      bestCandidateSan: json['bestCandidateSan'] as String?,
      cpLossVsWorstMaia: (json['cpLossVsWorstMaia'] as num?)?.toInt(),
      cpLossVsBestMaia: (json['cpLossVsBestMaia'] as num?)?.toInt(),
      stockfishBestScore: parseScore('stockfishBestScore'),
      stockfishBestUci: json['stockfishBestUci'] as String?,
      stockfishBestSan: json['stockfishBestSan'] as String?,
      cpLossVsStockfishBest: (json['cpLossVsStockfishBest'] as num?)?.toInt(),
    );
  }
}

/// Complete game analysis result for the interactive "Revisar los errores" flow.
class GameAnalysisResult {
  const GameAnalysisResult({
    required this.gameId,
    required this.userSide,
    required this.config,
    required this.analyzedMoves,
    required this.analyzedAt,
  });

  final String gameId;
  final ChessSide userSide;
  final AnalysisConfig config;
  final List<AnalyzedMove> analyzedMoves;
  final DateTime analyzedAt;

  List<AnalyzedMove> get userMoves =>
      analyzedMoves.where((m) => m.side == userSide).toList(growable: false);

  List<AnalyzedMove> get userMistakes =>
      userMoves.where((m) => m.isMistake).toList(growable: false);

  int get maiaAlignedCount =>
      userMoves.where((m) => m.isWithinMaiaPercentage).length;

  double get maiaAlignmentPercent =>
      userMoves.isEmpty ? 100.0 : (maiaAlignedCount / userMoves.length) * 100.0;

  double get mistakeFreePercent {
    if (userMoves.isEmpty) return 100.0;
    final ok = userMoves.length - userMistakes.length;
    return (ok / userMoves.length) * 100.0;
  }

  int get averageCpLossVsMaia {
    final losses = userMistakes
        .map(
          (m) =>
              m.cpLossVsBestMaia ??
              m.cpLossVsStockfishBest ??
              m.cpLossVsWorstMaia,
        )
        .whereType<int>()
        .toList();
    if (losses.isEmpty) return 0;
    final sum = losses.reduce((a, b) => a + b);
    return (sum / losses.length).round();
  }

  Map<String, dynamic> toJson() => {
    'gameId': gameId,
    'userSide': userSide.name,
    'config': config.toJson(),
    'analyzedMoves': analyzedMoves
        .map((m) => m.toJson())
        .toList(growable: false),
    'analyzedAt': analyzedAt.toUtc().toIso8601String(),
  };

  factory GameAnalysisResult.fromJson(Map<String, dynamic> json) {
    return GameAnalysisResult(
      gameId: json['gameId'] as String,
      userSide: ChessSide.values.byName(json['userSide'] as String),
      config: AnalysisConfig.fromJson(json['config'] as Map<String, dynamic>),
      analyzedMoves: (json['analyzedMoves'] as List<dynamic>)
          .map((e) => AnalyzedMove.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      analyzedAt: DateTime.parse(json['analyzedAt'] as String),
    );
  }
}
