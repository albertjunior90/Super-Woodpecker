import 'package:chess/chess.dart' as ch;
import 'package:super_woodpecker/engines/chess_uci_utils.dart';
import 'package:super_woodpecker/engines/stockfish_uci_helper.dart';
import 'package:super_woodpecker/models/analysis_models.dart';
import 'package:super_woodpecker/models/chess_game.dart';
import 'package:super_woodpecker/services/game_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ChessUciUtils', () {
    test('generates standard UCI for castling moves', () {
      const fen = 'r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1';
      final board = ch.Chess.fromFEN(fen);
      final legal = ChessUciUtils.legalStandardMoves(board);

      expect(legal.containsKey('e1g1'), isTrue);
      expect(legal.containsKey('e1c1'), isTrue);
    });

    test(
      'mirrors FEN and moves vertically for Black-to-move Maia-3 inputs',
      () {
        const blackToMove =
            'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1';
        final mirrored = ChessUciUtils.mirrorFen(blackToMove);

        expect(
          mirrored,
          'rnbqkbnr/pppp1ppp/8/4p3/8/8/PPPPPPPP/RNBQKBNR w KQkq e6 0 1',
        );
        expect(ChessUciUtils.mirrorMove('e2e4'), 'e7e5');
        expect(ChessUciUtils.mirrorMove('e7e8q'), 'e2e1q');
      },
    );

    test('encodes board tokens with exact 64x12 one-hot channels', () {
      final tokens = ChessUciUtils.boardToMaia3Tokens(
        ch.Chess.DEFAULT_POSITION,
      );
      expect(tokens.length, 64 * 12);
      // Square a1 = 0 -> white rook is index 3
      expect(tokens[0 * 12 + 3], 1.0);
      // Square e1 = 4 -> white king is index 5
      expect(tokens[4 * 12 + 5], 1.0);
      // Square e8 = 60 -> black king is index 11
      expect(tokens[60 * 12 + 11], 1.0);
    });
  });

  group('GameAnalyzer Maia % + Stockfish 19 rules', () {
    ChessGameSummary sampleGame({
      String pgn = '1. e4 {[%clk 0:03:00]} e5 {[%clk 0:03:00]} 2. Qh5 {[%clk 0:00:05]} Nc6 *',
    }) {
      return ChessGameSummary(
        id: 'g1',
        platform: GamePlatform.lichess,
        url: 'https://lichess.org/g1',
        whiteUsername: 'hero',
        blackUsername: 'villain',
        whiteElo: 1400,
        blackElo: 1400,
        userSide: ChessSide.white,
        result: '*',
        playedAt: DateTime(2026, 1, 1),
        timeControlLabel: '3+0',
        timeControlCategory: TimeControlCategory.blitz,
        pgn: pgn,
      );
    }

    test(
      'does NOT flag move inside Maia coverage percentage even with slow clock',
      () async {
        var stockfishCalls = 0;
        final analyzer = GameAnalyzer(
          maiaEvaluator: (fen, eloSelf, eloOppo) async {
            if (fen == ch.Chess.DEFAULT_POSITION) {
              return {'e2e4': 0.55, 'd2d4': 0.35, 'c2c4': 0.10};
            }
            return {'d1h5': 0.50, 'g1f3': 0.35, 'f1c4': 0.15};
          },
          stockfishEvaluator: (fen, moves, depth) async {
            stockfishCalls++;
            return {for (final m in moves) m: const StockfishScore(cp: 20)};
          },
        );

        final result = await analyzer.analyzeGame(
          sampleGame(),
          const AnalysisConfig(maiaElo: 1400, coveragePercent: 80),
        );

        expect(stockfishCalls, 0);
        expect(result.userMoves.length, 2);
        expect(result.userMistakes, isEmpty);
      },
    );

    test('flags mistake when outside Maia %, any Maia candidate exceeds played move by > 1 pawn, and eval <= +3.00', () async {
      var bestMoveCalls = 0;
      final analyzer = GameAnalyzer(
        maiaEvaluator: (fen, eloSelf, eloOppo) async {
          if (fen == ch.Chess.DEFAULT_POSITION) {
            return {'e2e4': 0.60, 'd2d4': 0.30, 'c2c4': 0.10};
          }
          // At move 2, Qh5 is outside top 80% (only g1f3 45% + f1c4 40% = 85%)
          return {'g1f3': 0.45, 'f1c4': 0.40, 'd1h5': 0.05, 'b1c3': 0.10};
        },
        stockfishEvaluator: (fen, moves, depth) async {
          // Even though f1c4 (-120) is worse than d1h5 (-80), g1f3 (+35)
          // exceeds d1h5 by 115cp (> 1 pawn), so d1h5 IS a mistake.
          return {
            'g1f3': const StockfishScore(cp: 35),
            'f1c4': const StockfishScore(cp: -120),
            'd1h5': const StockfishScore(cp: -80),
          };
        },
        stockfishBestMoveEvaluator: (fen, depth) async {
          bestMoveCalls++;
          return (bestMoveUci: 'b1c3', score: const StockfishScore(cp: 50));
        },
      );

      final result = await analyzer.analyzeGame(
        sampleGame(),
        const AnalysisConfig(maiaElo: 1400, coveragePercent: 80),
      );

      expect(bestMoveCalls, 0);
      expect(result.userMistakes.length, 1);
      final mistake = result.userMistakes.first;
      expect(mistake.playedSan, 'Qh5');
      expect(mistake.cpLossVsBestMaia, 115);
      expect(mistake.bestCandidateUci, 'g1f3');
      expect(mistake.bestCandidateSan, 'Nf3');
      expect(mistake.bestCandidateStockfishScore?.cp, 35);
      expect(mistake.maiaCandidatesInPercentage.map((c) => c.uci), [
        'g1f3',
        'f1c4',
      ]);
    });

    test('does NOT flag move outside Maia % when no Maia candidate exceeds it by > 1 pawn', () async {
      final analyzer = GameAnalyzer(
        maiaEvaluator: (fen, eloSelf, eloOppo) async {
          if (fen == ch.Chess.DEFAULT_POSITION) {
            return {'e2e4': 0.60, 'd2d4': 0.30, 'c2c4': 0.10};
          }
          return {'g1f3': 0.45, 'f1c4': 0.40, 'd1h5': 0.05, 'b1c3': 0.10};
        },
        stockfishEvaluator: (fen, moves, depth) async {
          // Best Maia candidate is g1f3 (+60); d1h5 (-40) is exactly 100cp
          // below (not > 1 pawn) -> NOT a mistake.
          return {
            'g1f3': const StockfishScore(cp: 60),
            'f1c4': const StockfishScore(cp: 25),
            'd1h5': const StockfishScore(cp: -40),
          };
        },
      );

      final result = await analyzer.analyzeGame(
        sampleGame(),
        const AnalysisConfig(maiaElo: 1400, coveragePercent: 80),
      );

      expect(result.userMistakes, isEmpty);
    });

    test('does NOT flag move outside Maia % when played move evaluates > +3.00 even if a Maia candidate is higher', () async {
      final analyzer = GameAnalyzer(
        maiaEvaluator: (fen, eloSelf, eloOppo) async {
          if (fen == ch.Chess.DEFAULT_POSITION) {
            return {'e2e4': 0.90, 'd2d4': 0.10};
          }
          return {'g1f3': 0.50, 'f1c4': 0.40, 'd1h5': 0.02, 'b1c3': 0.08};
        },
        stockfishEvaluator: (fen, moves, depth) async {
          return {
            'g1f3': const StockfishScore(cp: 650),
            'f1c4': const StockfishScore(cp: 550),
            'd1h5': const StockfishScore(cp: 320),
          };
        },
      );

      final result = await analyzer.analyzeGame(
        sampleGame(),
        const AnalysisConfig(maiaElo: 1400, coveragePercent: 80),
      );

      expect(result.userMistakes, isEmpty);
    });

    test('evaluateDeviationWithStockfish enforces > 100cp vs best Maia candidate and > +300cp rule', () {
      const candidates = [
        MaiaMoveCandidate(
          uci: 'g1f3',
          san: 'Nf3',
          probability: 0.45,
          cumulativeProbability: 0.45,
          stockfishScore: StockfishScore(cp: 200),
        ),
        MaiaMoveCandidate(
          uci: 'f1c4',
          san: 'Bc4',
          probability: 0.40,
          cumulativeProbability: 0.85,
          stockfishScore: StockfishScore(cp: -150),
        ),
      ];

      expect(GameAnalyzer.mistakeMinCpLossVsBestMaia, 100);
      expect(GameAnalyzer.goodEvalMinCp, 300);

      // Best Maia candidate is +200cp: 101cp below (+99) is a mistake.
      final aboveThreshold = GameAnalyzer.evaluateDeviationWithStockfish(
        playedScore: const StockfishScore(cp: 99),
        candidatesWithScores: candidates,
      );
      expect(aboveThreshold.isMistake, isTrue);
      expect(aboveThreshold.cpLossVsBestMaia, 101);
      expect(aboveThreshold.bestCandidateScore?.cp, 200);

      // Exactly 100cp below (+100) is NOT > 1 pawn -> good.
      final atThreshold = GameAnalyzer.evaluateDeviationWithStockfish(
        playedScore: const StockfishScore(cp: 100),
        candidatesWithScores: candidates,
      );
      expect(atThreshold.isMistake, isFalse);
      expect(atThreshold.cpLossVsBestMaia, 0);

      // > +3.00 (+301cp) is good even when a Maia candidate is mate in 2.
      const mateCandidates = [
        MaiaMoveCandidate(
          uci: 'g1f3',
          san: 'Nf3',
          probability: 0.80,
          cumulativeProbability: 0.80,
          stockfishScore: StockfishScore(mate: 2),
        ),
      ];
      final aboveThree = GameAnalyzer.evaluateDeviationWithStockfish(
        playedScore: const StockfishScore(cp: 301),
        candidatesWithScores: mateCandidates,
      );
      expect(aboveThree.isMistake, isFalse);
      expect(aboveThree.cpLossVsBestMaia, 0);

      // Exactly +3.00 (300cp) is NOT > +3.00 when a Maia candidate is +401cp.
      const highCandidates = [
        MaiaMoveCandidate(
          uci: 'g1f3',
          san: 'Nf3',
          probability: 0.80,
          cumulativeProbability: 0.80,
          stockfishScore: StockfishScore(cp: 401),
        ),
      ];
      final atExactThree = GameAnalyzer.evaluateDeviationWithStockfish(
        playedScore: const StockfishScore(cp: 300),
        candidatesWithScores: highCandidates,
      );
      expect(atExactThree.isMistake, isTrue);
      expect(atExactThree.cpLossVsBestMaia, 101);
    });

    test(
      'StockfishUciHelper parses multipv info lines and mate scores correctly',
      () {
        final parsed = <String, (int, StockfishScore)>{};
        StockfishUciHelper.parseInfoLine(
          'info depth 12 seldepth 18 multipv 1 score cp 45 nodes 1000 pv g1f3 g8f6',
          parsed,
        );
        StockfishUciHelper.parseInfoLine(
          'info depth 12 seldepth 18 multipv 2 score mate 2 nodes 1200 pv d1h5 g7g6',
          parsed,
        );

        expect(parsed['g1f3']?.$2.cp, 45);
        expect(parsed['d1h5']?.$2.mate, 2);
        expect(
          parsed['d1h5']!.$2.comparableValue >
              parsed['g1f3']!.$2.comparableValue,
          isTrue,
        );
      },
    );

    test(
      'StockfishUciHelper parses bestmove UCI and detects terminal checkmate/stalemate',
      () {
        expect(
          StockfishUciHelper.parseBestMoveUci([
            'info depth 12 score cp 42 pv g1f3',
            'bestmove g1f3 ponder g8f6',
          ]),
          'g1f3',
        );
        expect(
          StockfishUciHelper.parseBestMoveUci(['bestmove (none)']),
          isNull,
        );

        // Fool's mate position before Qh4#
        const preMateFen =
            'rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2';
        final mateScore = StockfishUciHelper.terminalScoreAfterMove(
          preMateFen,
          'd8h4',
        );
        expect(mateScore?.mate, 1);
      },
    );

    test('StockfishUciHelper parses multi-PV lines keeping deepest depth', () {
      final parsed = StockfishUciHelper.parseMultiPvLines([
        'info depth 8 multipv 1 score cp 20 pv e2e4 e7e5',
        'info depth 8 multipv 2 score cp 15 pv d2d4 d7d5',
        'info depth 12 multipv 1 score cp 35 upperbound pv e2e4',
        'info depth 12 multipv 2 score cp 25 pv d2d4 d7d5 c2c4',
        'info depth 12 multipv 1 score mate 3 pv e2e4 e7e5 d1h5',
        'bestmove e2e4 ponder e7e5',
      ]);

      expect(parsed.length, 2);
      expect(parsed[0].multiPv, 1);
      expect(parsed[0].depth, 12);
      expect(parsed[0].score.mate, 3);
      expect(parsed[0].pvUci, ['e2e4', 'e7e5', 'd1h5']);

      expect(parsed[1].multiPv, 2);
      expect(parsed[1].depth, 12);
      expect(parsed[1].score.cp, 25);
      expect(parsed[1].pvUci, ['d2d4', 'd7d5', 'c2c4']);
    });
  });

  group('Mistake review Stockfish > +3 and forced mate rules', () {
    const baseCandidates = [
      MaiaMoveCandidate(
        uci: 'g1f3',
        san: 'Nf3',
        probability: 0.55,
        cumulativeProbability: 0.55,
        stockfishScore: StockfishScore(cp: 320),
      ),
      MaiaMoveCandidate(
        uci: 'f1c4',
        san: 'Bc4',
        probability: 0.30,
        cumulativeProbability: 0.85,
        stockfishScore: StockfishScore(cp: 280),
      ),
    ];

    test('accepts proposed move strictly above +3.00 when no forced mate exists', () {
      final at301 = GameAnalyzer.evaluateReviewCandidateWithStockfish(
        proposedScore: const StockfishScore(cp: 301),
        positionBestScore: const StockfishScore(cp: 420),
        maiaCandidates: baseCandidates,
      );
      expect(at301.accepted, isTrue);
      expect(at301.rejectedDueToForcedMate, isFalse);

      final atExact300 = GameAnalyzer.evaluateReviewCandidateWithStockfish(
        proposedScore: const StockfishScore(cp: 300),
        positionBestScore: const StockfishScore(cp: 420),
        maiaCandidates: baseCandidates,
      );
      expect(atExact300.accepted, isFalse);
      expect(atExact300.rejectedDueToForcedMate, isFalse);

      final below300 = GameAnalyzer.evaluateReviewCandidateWithStockfish(
        proposedScore: const StockfishScore(cp: 250),
        positionBestScore: const StockfishScore(cp: 420),
        maiaCandidates: baseCandidates,
      );
      expect(below300.accepted, isFalse);
      expect(below300.rejectedDueToForcedMate, isFalse);
    });

    test('rejects > +3.00 move when Stockfish found a forced mate in the position', () {
      final blockedByPosMate = GameAnalyzer.evaluateReviewCandidateWithStockfish(
        proposedScore: const StockfishScore(cp: 520),
        positionBestScore: const StockfishScore(mate: 3),
        maiaCandidates: baseCandidates,
      );
      expect(blockedByPosMate.accepted, isFalse);
      expect(blockedByPosMate.rejectedDueToForcedMate, isTrue);
      expect(blockedByPosMate.forcedMateScore?.mate, 3);

      const candidatesWithMate = [
        MaiaMoveCandidate(
          uci: 'g1f3',
          san: 'Nf3',
          probability: 0.75,
          cumulativeProbability: 0.75,
          stockfishScore: StockfishScore(mate: 2),
        ),
      ];
      final blockedByCandMate =
          GameAnalyzer.evaluateReviewCandidateWithStockfish(
            proposedScore: const StockfishScore(cp: 450),
            positionBestScore: null,
            maiaCandidates: candidatesWithMate,
          );
      expect(blockedByCandMate.accepted, isFalse);
      expect(blockedByCandMate.rejectedDueToForcedMate, isTrue);
      expect(blockedByCandMate.forcedMateScore?.mate, 2);
    });

    test('accepts proposed move that itself forces checkmate, rejects negative mate', () {
      final winningMate = GameAnalyzer.evaluateReviewCandidateWithStockfish(
        proposedScore: const StockfishScore(mate: 4),
        positionBestScore: const StockfishScore(mate: 2),
        maiaCandidates: baseCandidates,
      );
      expect(winningMate.accepted, isTrue);
      expect(winningMate.rejectedDueToForcedMate, isFalse);

      final losingMate = GameAnalyzer.evaluateReviewCandidateWithStockfish(
        proposedScore: const StockfishScore(mate: -2),
        positionBestScore: const StockfishScore(cp: 400),
        maiaCandidates: baseCandidates,
      );
      expect(losingMate.accepted, isFalse);
      expect(losingMate.rejectedDueToForcedMate, isFalse);
    });

    test('evaluateReviewProposal skips best-move check when <= +3 and caches when > +3', () async {
      var bestMoveCalls = 0;
      const mistake = AnalyzedMove(
        ply: 3,
        moveNumber: 2,
        side: ChessSide.white,
        fenBefore: 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
        fenAfter: 'rnbqkbnr/pppp1ppp/8/4p2Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2',
        playedUci: 'd1h5',
        playedSan: 'Qh5',
        playedProbability: 0.05,
        isWithinMaiaPercentage: false,
        maiaCandidatesInPercentage: baseCandidates,
        allTopMaiaCandidates: baseCandidates,
        isMistake: true,
      );

      final analyzer = GameAnalyzer(
        stockfishEvaluator: (fen, moves, depth) async {
          final uci = moves.single;
          if (uci == 'a2a3') return {'a2a3': const StockfishScore(cp: 250)};
          if (uci == 'b1c3') return {'b1c3': const StockfishScore(cp: 350)};
          return {uci: const StockfishScore(mate: 2)};
        },
        stockfishBestMoveEvaluator: (fen, depth) async {
          bestMoveCalls++;
          return (
            bestMoveUci: 'f1b5',
            score: const StockfishScore(mate: 3),
          );
        },
      );

      // <= +300cp does not trigger full-position search
      final lowEval = await analyzer.evaluateReviewProposal(
        mistake: mistake,
        proposedUci: 'a2a3',
        stockfishDepth: 12,
      );
      expect(lowEval.accepted, isFalse);
      expect(bestMoveCalls, 0);

      // > +300cp triggers best-move check and rejects because mate: 3 exists
      final highEval = await analyzer.evaluateReviewProposal(
        mistake: mistake,
        proposedUci: 'b1c3',
        stockfishDepth: 12,
      );
      expect(highEval.accepted, isFalse);
      expect(highEval.rejectedDueToForcedMate, isTrue);
      expect(highEval.forcedMateScore?.mate, 3);
      expect(highEval.resolvedPositionBestScore, isTrue);
      expect(bestMoveCalls, 1);

      // Passing cached positionBestScore avoids re-querying bestMove
      final cachedEval = await analyzer.evaluateReviewProposal(
        mistake: mistake,
        proposedUci: 'b1c3',
        stockfishDepth: 12,
        cachedPositionBestScore: highEval.positionBestScore,
        hasCachedPositionBestScore: true,
      );
      expect(cachedEval.accepted, isFalse);
      expect(cachedEval.rejectedDueToForcedMate, isTrue);
      expect(bestMoveCalls, 1);

      // Forced mate move itself is accepted without needing best-move check
      final mateEval = await analyzer.evaluateReviewProposal(
        mistake: mistake,
        proposedUci: 'd1f3',
        stockfishDepth: 12,
      );
      expect(mateEval.accepted, isTrue);
      expect(bestMoveCalls, 1);
    });
  });
}
