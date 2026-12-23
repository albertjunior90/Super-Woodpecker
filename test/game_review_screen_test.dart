import 'package:chess/chess.dart' as ch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_woodpecker/engines/maia3_engine.dart';
import 'package:super_woodpecker/engines/stockfish_engine.dart';
import 'package:super_woodpecker/models/analysis_models.dart';
import 'package:super_woodpecker/models/chess_game.dart';
import 'package:super_woodpecker/screens/game_review_screen.dart';
import 'package:super_woodpecker/state/app_controller.dart';
import 'package:super_woodpecker/widgets/interactive_chess_board.dart';

class _FakeMaia3Engine extends Maia3Engine {
  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<Maia3Evaluation> evaluate(
    String fen, {
    required int eloSelf,
    int? eloOppo,
  }) async {
    if (fen == ch.Chess.DEFAULT_POSITION) {
      return const Maia3Evaluation(
        moveProbabilities: {'e2e4': 0.85, 'd2d4': 0.15},
        winProbability: 0.52,
      );
    }
    return const Maia3Evaluation(
      moveProbabilities: {
        'g1f3': 0.50,
        'f1c4': 0.35,
        'b1c3': 0.10,
        'd1h5': 0.05,
      },
      winProbability: 0.55,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FakeStockfishEngine implements StockfishEngine {
  _FakeStockfishEngine({
    required this.moveScores,
    required this.bestMoveResult,
    this.positionLinesBuilder,
  });

  final Map<String, StockfishScore> moveScores;
  ({String? bestMoveUci, StockfishScore? score}) bestMoveResult;
  final List<StockfishEngineLine> Function(String fen)? positionLinesBuilder;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<Map<String, StockfishScore>> evaluateMoves({
    required String fen,
    required List<String> searchMoves,
    required int depth,
  }) async {
    return {
      for (final m in searchMoves)
        if (moveScores.containsKey(m)) m: moveScores[m]!,
    };
  }

  @override
  Future<({String? bestMoveUci, StockfishScore? score})> evaluateBestMove({
    required String fen,
    required int depth,
  }) async {
    return bestMoveResult;
  }

  @override
  Future<List<StockfishEngineLine>> analyzePosition({
    required String fen,
    required int depth,
    int multiPv = 3,
  }) async {
    if (positionLinesBuilder != null) {
      return positionLinesBuilder!(fen).take(multiPv).toList();
    }
    return const [
      StockfishEngineLine(
        multiPv: 1,
        depth: 14,
        score: StockfishScore(cp: 35),
        pvUci: ['e2e4', 'e7e5'],
      ),
    ];
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  ChessGameSummary buildGame() => ChessGameSummary(
    id: 'test-game',
    platform: GamePlatform.lichess,
    url: 'https://lichess.org/test-game',
    whiteUsername: 'hero',
    blackUsername: 'villain',
    whiteElo: 1500,
    blackElo: 1500,
    userSide: ChessSide.white,
    result: '*',
    playedAt: DateTime(2026, 1, 1),
    timeControlLabel: '3+0',
    timeControlCategory: TimeControlCategory.blitz,
    pgn: '1. e4 e5 2. Qh5 Nc6 *',
  );

  Offset squareCenter(Rect boardRect, String square) {
    final file = square.codeUnitAt(0) - 'a'.codeUnitAt(0);
    final rank = int.parse(square[1]);
    final sqSize = boardRect.width / 8;
    return Offset(
      boardRect.left + (file + 0.5) * sqSize,
      boardRect.top + (8 - rank + 0.5) * sqSize,
    );
  }

  Future<void> playSquares(WidgetTester tester, String from, String to) async {
    final boardRect = tester.getRect(find.byType(InteractiveChessBoard));
    await tester.tapAt(squareCenter(boardRect, from));
    await tester.pump();
    await tester.tapAt(squareCenter(boardRect, to));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'mistake review rejects <= +3.00 and rejects > +3.00 when Stockfish found a forced mate',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sf = _FakeStockfishEngine(
        moveScores: {
          'g1f3': const StockfishScore(cp: 50),
          'f1c4': const StockfishScore(cp: 40),
          'd1h5': const StockfishScore(cp: -80),
          'b1c3': const StockfishScore(cp: 350),
          'a2a3': const StockfishScore(cp: 250),
        },
        bestMoveResult: (
          bestMoveUci: 'f1b5',
          score: const StockfishScore(mate: 3),
        ),
      );

      final controller = AppController(
        maiaEngine: _FakeMaia3Engine(),
        stockfishEngine: sf,
      );
      final game = buildGame();

      await tester.pumpWidget(
        MaterialApp(
          home: GameReviewScreen(controller: controller, game: game),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('ANALIZAR CON MAIA'));
      await tester.pumpAndSettle();

      expect(find.text('Precisión'), findsNothing);
      expect(find.text('50% Maia'), findsOneWidget);

      await tester.tap(find.textContaining('REVISAR LOS ERRORES'));
      await tester.pumpAndSettle();

      final board = tester.widget<InteractiveChessBoard>(
        find.byType(InteractiveChessBoard),
      );
      expect(board.arrows, isEmpty);
      expect(find.textContaining('Mejor de Maia'), findsNothing);
      expect(find.textContaining('Peor esperada de Maia'), findsNothing);

      // 1) Move <= +3.00 outside Maia % is rejected.
      await playSquares(tester, 'a2', 'a3');
      expect(
        find.textContaining('fuera de las jugadas esperadas por Maia'),
        findsOneWidget,
      );

      // 2) Move > +3.00 is rejected because Stockfish found forced mate (#3).
      await playSquares(tester, 'b1', 'c3');
      expect(find.textContaining('pero hay un mate forzado (#3)'), findsOneWidget);
    },
  );

  testWidgets(
    'mistake review accepts > +3.00 in Stockfish when no forced mate exists',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sf = _FakeStockfishEngine(
        moveScores: {
          'g1f3': const StockfishScore(cp: 50),
          'f1c4': const StockfishScore(cp: 40),
          'd1h5': const StockfishScore(cp: -80),
          'b1c3': const StockfishScore(cp: 350),
        },
        bestMoveResult: (
          bestMoveUci: 'b1c3',
          score: const StockfishScore(cp: 350),
        ),
      );

      final controller = AppController(
        maiaEngine: _FakeMaia3Engine(),
        stockfishEngine: sf,
      );
      final game = buildGame();

      await tester.pumpWidget(
        MaterialApp(
          home: GameReviewScreen(controller: controller, game: game),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('ANALIZAR CON MAIA'));
      await tester.pumpAndSettle();

      expect(find.text('Precisión'), findsNothing);
      expect(find.text('50% Maia'), findsOneWidget);

      await tester.tap(find.textContaining('REVISAR LOS ERRORES'));
      await tester.pumpAndSettle();

      await playSquares(tester, 'b1', 'c3');
      expect(
        find.textContaining('alcanza +3.50 en Stockfish 19 (> +3.00)'),
        findsOneWidget,
      );
      expect(find.text('Finalizar revisión'), findsOneWidget);
    },
  );

  testWidgets(
    'allows playing off-book sequences and analyzing them with Stockfish like Lichess',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final analyzedFens = <String>[];
      final sf = _FakeStockfishEngine(
        moveScores: const {},
        bestMoveResult: (bestMoveUci: 'd2d4', score: const StockfishScore(cp: 30)),
        positionLinesBuilder: (fen) {
          analyzedFens.add(fen);
          // After 1. d4 (Black to move)
          if (fen.contains('3P4/8/PPP1PPPP')) {
            return const [
              StockfishEngineLine(
                multiPv: 1,
                depth: 14,
                score: StockfishScore(cp: -25), // -0.25 for Black => +0.25 for White
                pvUci: ['d7d5', 'c2c4'],
              ),
              StockfishEngineLine(
                multiPv: 2,
                depth: 14,
                score: StockfishScore(cp: -40), // +0.40 for White
                pvUci: ['g8f6', 'c2c4'],
              ),
            ];
          }
          // After 1. d4 d5 (White to move)
          if (fen.contains('3p4/8/3P4')) {
            return const [
              StockfishEngineLine(
                multiPv: 1,
                depth: 14,
                score: StockfishScore(cp: 45),
                pvUci: ['c2c4', 'e7e6'],
              ),
            ];
          }
          // After 1. d4 d5 2. c4 (Black to move)
          return const [
            StockfishEngineLine(
              multiPv: 1,
              depth: 14,
              score: StockfishScore(cp: -35), // +0.35 for White
              pvUci: ['e7e6', 'b1c3'],
            ),
          ];
        },
      );

      final controller = AppController(
        maiaEngine: _FakeMaia3Engine(),
        stockfishEngine: sf,
      );
      final game = buildGame();

      await tester.pumpWidget(
        MaterialApp(
          home: GameReviewScreen(controller: controller, game: game),
        ),
      );
      await tester.pumpAndSettle();

      // Play 1. d4 on the board directly (not played in the game 1. e4 e5 ...).
      await playSquares(tester, 'd2', 'd4');

      expect(find.text('Variante desde jugada 0'), findsOneWidget);
      expect(find.text('1. d4'), findsOneWidget);
      expect(find.text('Jugada 0 (+1) / 4'), findsOneWidget);
      expect(find.text('+0.25'), findsWidgets);
      expect(find.text('1... d5'), findsOneWidget);

      // Follow Stockfish PV line by tapping '2. c4' (plays 1... d5 2. c4).
      await tester.tap(find.text('2. c4').first);
      await tester.pumpAndSettle();

      expect(find.text('Jugada 0 (+3) / 4'), findsOneWidget);
      expect(find.text('2. c4'), findsWidgets);
      expect(find.text('+0.35'), findsWidgets);
      expect(analyzedFens.length, greaterThanOrEqualTo(2));

      // Step back one move in the variation to 1... d5.
      await tester.tap(find.byTooltip('Anterior'));
      await tester.pumpAndSettle();
      expect(find.text('Jugada 0 (+2) / 4'), findsOneWidget);

      // Return to the original game.
      await tester.tap(find.text('Volver a partida'));
      await tester.pumpAndSettle();
      expect(find.text('Variante desde jugada 0'), findsNothing);
      expect(find.text('Jugada 0 / 4'), findsOneWidget);
    },
  );
}
