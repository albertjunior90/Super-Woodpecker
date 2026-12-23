import 'package:chess/chess.dart' as ch;

import '../engines/chess_uci_utils.dart';
import '../engines/maia3_engine.dart';
import '../engines/stockfish_engine.dart';
import '../models/analysis_models.dart';
import '../models/chess_game.dart';

/// Abstraction for Maia position evaluation (facilitates unit testing).
typedef MaiaPositionEvaluator = Future<Map<String, double>> Function(
  String fen,
  int eloSelf,
  int eloOppo,
);

/// Abstraction for Stockfish multi-move evaluation (facilitates unit testing).
typedef StockfishMovesEvaluator = Future<Map<String, StockfishScore>> Function(
  String fen,
  List<String> searchMoves,
  int depth,
);

/// Abstraction for Stockfish unrestricted best-move evaluation.
typedef StockfishBestMoveEvaluator =
    Future<({String? bestMoveUci, StockfishScore? score})> Function(
      String fen,
      int depth,
    );

class AnalysisProgress {
  const AnalysisProgress({
    required this.currentPly,
    required this.totalPlies,
    required this.phaseLabel,
  });

  final int currentPly;
  final int totalPlies;
  final String phaseLabel;

  double get fraction => totalPlies == 0 ? 0.0 : currentPly / totalPlies;
}

/// Analyzes a chess game using Maia-3 (600–2600) + Stockfish 19.
///
/// A user move is flagged as a mistake if and only if:
/// 1) It falls outside Maia's candidate moves up to [AnalysisConfig.coveragePercent],
/// 2) At least one Maia candidate within that percentage exceeds the played move
///    by more than 1 pawn (> 100cp) under Stockfish 19, AND
/// 3) The played move's Stockfish 19 evaluation is not greater than +3.00
///    (> 300cp or winning mate).
class GameAnalyzer {
  GameAnalyzer({
    Maia3Engine? maiaEngine,
    StockfishEngine? stockfishEngine,
    MaiaPositionEvaluator? maiaEvaluator,
    StockfishMovesEvaluator? stockfishEvaluator,
    StockfishBestMoveEvaluator? stockfishBestMoveEvaluator,
  }) : _maiaEvaluator =
           maiaEvaluator ??
           ((fen, eloSelf, eloOppo) async {
             final engine = maiaEngine ?? Maia3Engine();
             final eval = await engine.evaluate(
               fen,
               eloSelf: eloSelf,
               eloOppo: eloOppo,
             );
             return eval.moveProbabilities;
           }),
       _stockfishEvaluator =
           stockfishEvaluator ??
           ((fen, searchMoves, depth) async {
             final engine = stockfishEngine ?? StockfishEngine();
             return engine.evaluateMoves(
               fen: fen,
               searchMoves: searchMoves,
               depth: depth,
             );
           }),
       _stockfishBestMoveEvaluator =
           stockfishBestMoveEvaluator ??
           ((fen, depth) async {
             final engine = stockfishEngine ?? StockfishEngine();
             return engine.evaluateBestMove(fen: fen, depth: depth);
           });

  final MaiaPositionEvaluator _maiaEvaluator;
  final StockfishMovesEvaluator _stockfishEvaluator;
  final StockfishBestMoveEvaluator _stockfishBestMoveEvaluator;

  /// Threshold (in centipawns) above which a Maia candidate within the selected
  /// percentage beating the played move flags a mistake: > 1 pawn (> 100cp).
  static const mistakeMinCpLossVsBestMaia = 100;

  /// Minimum Stockfish evaluation (> +3.00 pawns = > 300cp) for a move to be
  /// considered good regardless of Maia candidates (in game analysis) or
  /// accepted in review when no forced mate was found.
  static const goodEvalMinCp = 300;

  /// Legacy alias kept for compatibility with callers/tests.
  static const mistakeMinCpLossVsWorstMaia = mistakeMinCpLossVsBestMaia;

  /// Legacy alias kept for compatibility with callers/tests.
  static const reviewStockfishMinCp = goodEvalMinCp;

  /// Returns true when [score] is strictly above +3.00 pawns (cp > 300 or
  /// a winning forced mate).
  static bool isScoreAboveThree(StockfishScore score) {
    if (score.mate != null) return score.mate! > 0;
    return (score.cp ?? 0) > goodEvalMinCp;
  }

  /// Pure helper that selects Maia candidates up to [coveragePercent] (1..100).
  /// Always includes at least the top-probability move.
  static List<MaiaMoveCandidate> selectCandidatesWithinPercentage({
    required String fen,
    required Map<String, double> sortedMoveProbabilities,
    required double coveragePercent,
  }) {
    final threshold = (coveragePercent / 100.0).clamp(0.01, 1.0);
    final board = ch.Chess.fromFEN(fen);
    final legalMoves = ChessUciUtils.legalStandardMoves(board);
    final selected = <MaiaMoveCandidate>[];
    var cumulative = 0.0;

    for (final entry in sortedMoveProbabilities.entries) {
      final move = legalMoves[entry.key];
      if (move == null) continue;
      final san = ChessUciUtils.sanForMove(fen, move);
      cumulative += entry.value;
      selected.add(
        MaiaMoveCandidate(
          uci: entry.key,
          san: san,
          probability: entry.value,
          cumulativeProbability: cumulative,
        ),
      );
      if (cumulative >= threshold) break;
    }

    return selected;
  }

  /// Pure decision helper: determines whether a move outside Maia's percentage
  /// is a mistake under Stockfish.
  ///
  /// The move is flagged as a mistake (`isMistake = true`) iff:
  /// - [playedScore] is NOT above +3.00 (`cp > 300` or `mate > 0`), AND
  /// - At least one candidate in [candidatesWithScores] exceeds [playedScore]
  ///   by strictly more than 1 pawn (`> 100` cp).
  static ({
    bool isMistake,
    StockfishScore? worstCandidateScore,
    StockfishScore? bestCandidateScore,
    MaiaMoveCandidate? bestCandidate,
    int? cpLossVsWorstMaia,
    int? cpLossVsBestMaia,
  })
  evaluateDeviationWithStockfish({
    required StockfishScore? playedScore,
    required List<MaiaMoveCandidate> candidatesWithScores,
  }) {
    MaiaMoveCandidate? worstCandidate;
    MaiaMoveCandidate? bestCandidate;

    for (final candidate in candidatesWithScores) {
      final score = candidate.stockfishScore;
      if (score == null) continue;
      if (worstCandidate == null ||
          score.comparableValue <
              worstCandidate.stockfishScore!.comparableValue) {
        worstCandidate = candidate;
      }
      if (bestCandidate == null ||
          score.comparableValue >
              bestCandidate.stockfishScore!.comparableValue) {
        bestCandidate = candidate;
      }
    }

    final bestCandScore = bestCandidate?.stockfishScore;

    if (playedScore == null || bestCandScore == null) {
      return (
        isMistake: false,
        worstCandidateScore: worstCandidate?.stockfishScore,
        bestCandidateScore: bestCandScore,
        bestCandidate: bestCandidate,
        cpLossVsWorstMaia: null,
        cpLossVsBestMaia: null,
      );
    }

    if (isScoreAboveThree(playedScore)) {
      return (
        isMistake: false,
        worstCandidateScore: worstCandidate?.stockfishScore,
        bestCandidateScore: bestCandScore,
        bestCandidate: bestCandidate,
        cpLossVsWorstMaia: worstCandidate != null ? 0 : null,
        cpLossVsBestMaia: 0,
      );
    }

    final rawDiffVsBest =
        bestCandScore.comparableValue - playedScore.comparableValue;
    final isMistake = rawDiffVsBest > mistakeMinCpLossVsBestMaia;
    final cpLossVsBest = isMistake ? rawDiffVsBest : 0;
    final cpLossVsWorst = worstCandidate == null
        ? null
        : (isMistake
              ? worstCandidate.stockfishScore!.comparableValue -
                    playedScore.comparableValue
              : 0);

    return (
      isMistake: isMistake,
      worstCandidateScore: worstCandidate?.stockfishScore,
      bestCandidateScore: bestCandScore,
      bestCandidate: bestCandidate,
      cpLossVsWorstMaia: cpLossVsWorst,
      cpLossVsBestMaia: cpLossVsBest,
    );
  }

  static StockfishScore? _bestForcedMateScore(
    StockfishScore? positionBestScore,
    List<MaiaMoveCandidate> candidates,
  ) {
    StockfishScore? bestMate;
    void consider(StockfishScore? score) {
      if (score?.mate != null && score!.mate! > 0) {
        if (bestMate == null || score.mate! < bestMate!.mate!) {
          bestMate = score;
        }
      }
    }

    consider(positionBestScore);
    for (final c in candidates) {
      consider(c.stockfishScore);
    }
    return bestMate;
  }

  /// Pure decision helper for interactive mistake review:
  ///
  /// Accepts a proposed move outside Maia's percentage when:
  /// - [proposedScore] itself forces checkmate (`mate > 0`), OR
  /// - Stockfish has NOT found a forced mate in the position AND
  ///   `proposedScore` is strictly greater than +3.00 pawns (`cp > 300`).
  static ({
    bool accepted,
    bool rejectedDueToForcedMate,
    StockfishScore? forcedMateScore,
  })
  evaluateReviewCandidateWithStockfish({
    required StockfishScore? proposedScore,
    required StockfishScore? positionBestScore,
    required List<MaiaMoveCandidate> maiaCandidates,
  }) {
    final forcedMateScore = _bestForcedMateScore(
      positionBestScore,
      maiaCandidates,
    );

    if (proposedScore == null) {
      return (
        accepted: false,
        rejectedDueToForcedMate: false,
        forcedMateScore: forcedMateScore,
      );
    }

    if (proposedScore.mate != null && proposedScore.mate! > 0) {
      return (
        accepted: true,
        rejectedDueToForcedMate: false,
        forcedMateScore: forcedMateScore,
      );
    }

    final isAbovePlusThree = (proposedScore.cp ?? 0) > reviewStockfishMinCp;
    if (forcedMateScore != null) {
      return (
        accepted: false,
        rejectedDueToForcedMate: isAbovePlusThree,
        forcedMateScore: forcedMateScore,
      );
    }

    return (
      accepted: isAbovePlusThree,
      rejectedDueToForcedMate: false,
      forcedMateScore: null,
    );
  }

  /// Evaluates a user-proposed review move outside Maia's percentage with
  /// Stockfish 19, checking for forced mates in the position whenever the
  /// proposed move evaluates above +3.00 pawns.
  Future<({
    bool accepted,
    bool rejectedDueToForcedMate,
    StockfishScore? proposedScore,
    StockfishScore? forcedMateScore,
    StockfishScore? positionBestScore,
    bool resolvedPositionBestScore,
  })>
  evaluateReviewProposal({
    required AnalyzedMove mistake,
    required String proposedUci,
    required int stockfishDepth,
    StockfishScore? cachedPositionBestScore,
    bool hasCachedPositionBestScore = false,
  }) async {
    final sfScores = await _stockfishEvaluator(
      mistake.fenBefore,
      [proposedUci],
      stockfishDepth,
    );
    final proposedScore = sfScores[proposedUci];

    var positionBestScore = cachedPositionBestScore;
    var resolvedPositionBestScore = hasCachedPositionBestScore;

    final needsForcedMateCheck =
        proposedScore != null &&
        proposedScore.mate == null &&
        (proposedScore.cp ?? 0) > reviewStockfishMinCp;

    if (needsForcedMateCheck &&
        !resolvedPositionBestScore &&
        _bestForcedMateScore(null, mistake.maiaCandidatesInPercentage) ==
            null) {
      final bestResult = await _stockfishBestMoveEvaluator(
        mistake.fenBefore,
        stockfishDepth,
      );
      positionBestScore = bestResult.score;
      resolvedPositionBestScore = true;
    }

    final decision = evaluateReviewCandidateWithStockfish(
      proposedScore: proposedScore,
      positionBestScore: positionBestScore,
      maiaCandidates: mistake.maiaCandidatesInPercentage,
    );

    return (
      accepted: decision.accepted,
      rejectedDueToForcedMate: decision.rejectedDueToForcedMate,
      proposedScore: proposedScore,
      forcedMateScore: decision.forcedMateScore,
      positionBestScore: positionBestScore,
      resolvedPositionBestScore: resolvedPositionBestScore,
    );
  }

  Future<GameAnalysisResult> analyzeGame(
    ChessGameSummary game,
    AnalysisConfig config, {
    void Function(AnalysisProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final parsed = ChessUciUtils.parsePgn(game.pgn);
    final plies = parsed.plies;
    final totalPlies = plies.length;
    final analyzedMoves = <AnalyzedMove>[];

    final oppoElo = game.opponentElo ?? config.maiaElo;

    for (var i = 0; i < plies.length; i++) {
      if (isCancelled?.call() ?? false) {
        throw const AnalysisCancelledException();
      }

      final plyData = plies[i];
      if (plyData.side != game.userSide) {
        analyzedMoves.add(
          AnalyzedMove(
            ply: plyData.ply,
            moveNumber: plyData.moveNumber,
            side: plyData.side,
            fenBefore: plyData.fenBefore,
            fenAfter: plyData.fenAfter,
            playedUci: plyData.uci,
            playedSan: plyData.san,
            playedProbability: 0,
            isWithinMaiaPercentage: true,
            maiaCandidatesInPercentage: const [],
            allTopMaiaCandidates: const [],
            isMistake: false,
          ),
        );
        continue;
      }

      onProgress?.call(
        AnalysisProgress(
          currentPly: plyData.ply,
          totalPlies: totalPlies,
          phaseLabel:
              'Analizando jugada ${plyData.moveNumber} (${plyData.side.labelEs}) con Maia ${config.maiaElo}...',
        ),
      );

      final maiaProbs = await _maiaEvaluator(
        plyData.fenBefore,
        config.maiaElo,
        oppoElo,
      );

      final candidatesInPct = selectCandidatesWithinPercentage(
        fen: plyData.fenBefore,
        sortedMoveProbabilities: maiaProbs,
        coveragePercent: config.coveragePercent,
      );

      final board = ch.Chess.fromFEN(plyData.fenBefore);
      final legalMoves = ChessUciUtils.legalStandardMoves(board);
      final topDisplayCandidates = <MaiaMoveCandidate>[];
      var cum = 0.0;
      for (final entry in maiaProbs.entries.take(5)) {
        final candMove = legalMoves[entry.key];
        if (candMove == null) continue;
        final san = ChessUciUtils.sanForMove(plyData.fenBefore, candMove);
        cum += entry.value;
        topDisplayCandidates.add(
          MaiaMoveCandidate(
            uci: entry.key,
            san: san,
            probability: entry.value,
            cumulativeProbability: cum,
          ),
        );
      }

      final playedProb = maiaProbs[plyData.uci] ?? 0.0;
      final isWithinPct = candidatesInPct.any((c) => c.uci == plyData.uci);

      var enrichedCandidates = candidatesInPct;
      StockfishScore? playedSfScore;
      StockfishScore? worstSfScore;
      StockfishScore? bestSfScore;
      String? bestCandUci = candidatesInPct.isNotEmpty
          ? candidatesInPct.first.uci
          : null;
      String? bestCandSan = candidatesInPct.isNotEmpty
          ? candidatesInPct.first.san
          : null;
      var isMistake = false;
      int? cpLossVsWorst;
      int? cpLossVsBest;

      if (!isWithinPct && candidatesInPct.isNotEmpty) {
        onProgress?.call(
          AnalysisProgress(
            currentPly: plyData.ply,
            totalPlies: totalPlies,
            phaseLabel:
                'Verificando jugada ${plyData.moveNumber} (${plyData.san}) con Stockfish 19...',
          ),
        );

        final searchMoves = [...candidatesInPct.map((c) => c.uci), plyData.uci];
        final sfScores = await _stockfishEvaluator(
          plyData.fenBefore,
          searchMoves,
          config.stockfishDepth,
        );

        playedSfScore = sfScores[plyData.uci];
        enrichedCandidates = candidatesInPct
            .map((c) => c.copyWith(stockfishScore: sfScores[c.uci]))
            .toList(growable: false);

        final decision = evaluateDeviationWithStockfish(
          playedScore: playedSfScore,
          candidatesWithScores: enrichedCandidates,
        );

        isMistake = decision.isMistake;
        worstSfScore = decision.worstCandidateScore;
        bestSfScore = decision.bestCandidateScore;
        if (decision.bestCandidate != null) {
          bestCandUci = decision.bestCandidate!.uci;
          bestCandSan = decision.bestCandidate!.san;
        }
        cpLossVsWorst = decision.cpLossVsWorstMaia;
        cpLossVsBest = decision.cpLossVsBestMaia;
      }

      analyzedMoves.add(
        AnalyzedMove(
          ply: plyData.ply,
          moveNumber: plyData.moveNumber,
          side: plyData.side,
          fenBefore: plyData.fenBefore,
          fenAfter: plyData.fenAfter,
          playedUci: plyData.uci,
          playedSan: plyData.san,
          playedProbability: playedProb,
          isWithinMaiaPercentage: isWithinPct,
          maiaCandidatesInPercentage: enrichedCandidates,
          allTopMaiaCandidates: topDisplayCandidates,
          isMistake: isMistake,
          playedStockfishScore: playedSfScore,
          worstCandidateStockfishScore: worstSfScore,
          bestCandidateStockfishScore: bestSfScore,
          bestCandidateUci: bestCandUci,
          bestCandidateSan: bestCandSan,
          cpLossVsWorstMaia: cpLossVsWorst,
          cpLossVsBestMaia: cpLossVsBest,
        ),
      );
    }

    return GameAnalysisResult(
      gameId: game.uniqueKey,
      userSide: game.userSide,
      config: config,
      analyzedMoves: analyzedMoves,
      analyzedAt: DateTime.now(),
    );
  }
}

class AnalysisCancelledException implements Exception {
  const AnalysisCancelledException();
}
