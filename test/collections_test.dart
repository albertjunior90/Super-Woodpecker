import 'package:chess/chess.dart' as ch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_woodpecker/engines/maia3_engine.dart';
import 'package:super_woodpecker/engines/stockfish_engine.dart';
import 'package:super_woodpecker/models/analysis_models.dart';
import 'package:super_woodpecker/models/chess_game.dart';
import 'package:super_woodpecker/screens/collection_detail_screen.dart';
import 'package:super_woodpecker/screens/game_review_screen.dart';
import 'package:super_woodpecker/screens/home_screen.dart';
import 'package:super_woodpecker/state/app_controller.dart';
import 'package:super_woodpecker/widgets/interactive_chess_board.dart';

class _TestMaia3Engine extends Maia3Engine {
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
        'g1f3': 0.55,
        'f1c4': 0.30,
        'd1h5': 0.05,
        'b1c3': 0.10,
      },
      winProbability: 0.55,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _TestStockfishEngine implements StockfishEngine {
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
        m: m == 'd1h5'
            ? const StockfishScore(cp: -90)
            : const StockfishScore(cp: 50),
    };
  }

  @override
  Future<({String? bestMoveUci, StockfishScore? score})> evaluateBestMove({
    required String fen,
    required int depth,
  }) async => (bestMoveUci: 'g1f3', score: const StockfishScore(cp: 50));

  @override
  Future<List<StockfishEngineLine>> analyzePosition({
    required String fen,
    required int depth,
    int multiPv = 3,
  }) async => const [];

  @override
  Future<void> dispose() async {}
}

ChessGameSummary _sampleGame(String id, {String opening = 'King Pawn'}) {
  return ChessGameSummary(
    id: id,
    platform: GamePlatform.lichess,
    url: 'https://lichess.org/$id',
    whiteUsername: 'hero_$id',
    blackUsername: 'villain_$id',
    whiteElo: 1800,
    blackElo: 1800,
    userSide: ChessSide.white,
    result: '1-0',
    playedAt: DateTime(2026, 1, 1).add(Duration(hours: id.hashCode % 24)),
    timeControlLabel: '5+0',
    timeControlCategory: TimeControlCategory.blitz,
    pgn: '1. e4 e5 2. Qh5 Nc6 *',
    openingName: opening,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Game collections persistence & cycle tracking', () {
    test(
      'persists collections, game order, resume position, and completed cycles across restarts',
      () async {
        final g1 = _sampleGame('g1');
        final g2 = _sampleGame('g2');
        final g3 = _sampleGame('g3');

        final ctrl1 = AppController(
          maiaEngine: _TestMaia3Engine(),
          stockfishEngine: _TestStockfishEngine(),
        );
        await ctrl1.init();

        final col = await ctrl1.createCollection('Mi Woodpecker', initialGame: g1);
        expect(await ctrl1.addGameToCollection(col.id, g2), isTrue);
        expect(await ctrl1.addGameToCollection(col.id, g3), isTrue);
        // Duplicate in same collection is ignored.
        expect(await ctrl1.addGameToCollection(col.id, g2), isFalse);

        // Advance to 3rd game (index 2) and mistake index 1, and analyze g3 so
        // cached analysis is also persisted.
        await ctrl1.analyzeGame(g3);
        await ctrl1.setCollectionProgress(
          col.id,
          gameIndex: 2,
          mistakeIndex: 1,
        );

        // Simulate app restart with a fresh AppController.
        final ctrl2 = AppController(
          maiaEngine: _TestMaia3Engine(),
          stockfishEngine: _TestStockfishEngine(),
        );
        await ctrl2.init();

        final loaded = ctrl2.getCollectionById(col.id)!;
        expect(loaded.name, 'Mi Woodpecker');
        expect(loaded.games.map((g) => g.id).toList(), ['g1', 'g2', 'g3']);
        expect(loaded.currentGameIndex, 2);
        expect(loaded.currentMistakeIndex, 1);
        expect(loaded.completedCycles, 0);
        expect(ctrl2.getCachedAnalysis(g3), isNotNull);

        // Completing the 3rd (last) game increments completedCycles and resets to 0.
        final res1 = await ctrl2.completeCollectionGameReview(col.id, 2);
        expect(res1.cycleCompleted, isTrue);
        expect(res1.nextGameIndex, isNull);
        expect(res1.collection!.completedCycles, 1);
        expect(res1.collection!.currentGameIndex, 0);
        expect(res1.collection!.currentMistakeIndex, 0);

        // Walk through a full 2nd cycle: game 0 -> 1 -> 2 -> cycle 2.
        final step1 = await ctrl2.completeCollectionGameReview(col.id, 0);
        expect(step1.cycleCompleted, isFalse);
        expect(step1.nextGameIndex, 1);

        final step2 = await ctrl2.completeCollectionGameReview(col.id, 1);
        expect(step2.cycleCompleted, isFalse);
        expect(step2.nextGameIndex, 2);

        final step3 = await ctrl2.completeCollectionGameReview(col.id, 2);
        expect(step3.cycleCompleted, isTrue);
        expect(step3.collection!.completedCycles, 2);
        expect(step3.collection!.currentGameIndex, 0);

        // Reordering preserves pointer to the active game.
        await ctrl2.setCollectionProgress(col.id, gameIndex: 2);
        await ctrl2.reorderCollectionGames(col.id, 2, 0); // moves g3 to index 0
        final reordered = ctrl2.getCollectionById(col.id)!;
        expect(reordered.games.map((g) => g.id).toList(), ['g3', 'g1', 'g2']);
        expect(reordered.currentGameIndex, 0);

        // Removing a game before currentGameIndex adjusts currentGameIndex.
        await ctrl2.setCollectionProgress(col.id, gameIndex: 2); // pointing to g2
        await ctrl2.removeGameFromCollection(col.id, g3.uniqueKey);
        final afterRemove = ctrl2.getCollectionById(col.id)!;
        expect(afterRemove.games.map((g) => g.id).toList(), ['g1', 'g2']);
        expect(afterRemove.currentGameIndex, 1);
      },
    );
  });

  group('Collections UI workflow', () {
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
      'collects game into new or existing collection, resumes at 3rd game, and counts completed cycles',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final g1 = _sampleGame('g1');
        final g2 = _sampleGame('g2');
        final g3 = _sampleGame('g3');

        final controller = AppController(
          maiaEngine: _TestMaia3Engine(),
          stockfishEngine: _TestStockfishEngine(),
        );
        await controller.init();

        // 1) Enter game g1 and tap "Coleccionar" -> create a new collection.
        await tester.pumpWidget(
          MaterialApp(
            home: GameReviewScreen(controller: controller, game: g1),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Coleccionar'));
        await tester.pumpAndSettle();

        expect(find.text('Coleccionar partida'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Táctica Blunders');
        await tester.tap(find.text('Crear colección y agregar'));
        await tester.pumpAndSettle();

        expect(controller.collections.length, 1);
        final colId = controller.collections.first.id;

        // 2) Enter game g2 and tap "Coleccionar" -> add to existing collection.
        await tester.pumpWidget(
          MaterialApp(
            home: GameReviewScreen(controller: controller, game: g2),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Coleccionar'));
        await tester.pumpAndSettle();
        expect(find.text('Agregar a una colección existente'), findsOneWidget);
        await tester.tap(find.text('Táctica Blunders'));
        await tester.pumpAndSettle();

        // Add g3 and set saved progress at the 3rd game (index 2).
        await controller.addGameToCollection(colId, g3);
        await controller.setCollectionProgress(colId, gameIndex: 2);

        // 3) Open HomeScreen -> Colecciones tab -> CollectionDetailScreen.
        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(controller: controller)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Colecciones'));
        await tester.pumpAndSettle();

        expect(find.text('Táctica Blunders'), findsOneWidget);
        expect(
          find.text('3 partidas · Te quedaste en la 3ª de 3'),
          findsOneWidget,
        );
        expect(find.text('Ciclos completados: 0'), findsOneWidget);

        await tester.tap(find.text('Táctica Blunders'));
        await tester.pumpAndSettle();

        expect(find.byType(CollectionDetailScreen), findsOneWidget);
        expect(
          find.textContaining('Te quedaste en la partida 3 de 3: hero_g3 vs villain_g3'),
          findsOneWidget,
        );

        // 4) Resume error review from the 3rd game and complete the cycle.
        await tester.tap(find.text('CONTINUAR REVISIÓN (PARTIDA 3 DE 3)'));
        await tester.pumpAndSettle();

        expect(
          find.text('Táctica Blunders · Partida 3 de 3'),
          findsOneWidget,
        );
        expect(find.text('Ciclos: 0'), findsOneWidget);

        // Solve the mistake on g3 with Nf3 (g1f3) and complete the collection.
        await playSquares(tester, 'g1', 'f3');
        expect(find.text('Completar colección (Ciclo #1)'), findsOneWidget);

        await tester.tap(find.text('Completar colección (Ciclo #1)'));
        await tester.pumpAndSettle();

        // Returned to CollectionDetailScreen with cycle count = 1 and reset to 1st game.
        expect(find.byType(CollectionDetailScreen), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const ValueKey('collection-cycles-count'))).data,
          '1',
        );
        expect(
          find.textContaining('Te quedaste en la partida 1 de 3: hero_g1 vs villain_g1'),
          findsOneWidget,
        );
      },
    );
  });
}
