import '../models/analysis_models.dart';
import 'stockfish_engine.dart';

StockfishEngine createPlatformStockfishEngine() => _StubStockfishEngine();

class _StubStockfishEngine implements StockfishEngine {
  @override
  Future<void> ensureInitialized() async {
    throw UnsupportedError('Stockfish is not supported on this platform.');
  }

  @override
  Future<Map<String, StockfishScore>> evaluateMoves({
    required String fen,
    required List<String> searchMoves,
    required int depth,
  }) async {
    throw UnsupportedError('Stockfish is not supported on this platform.');
  }

  @override
  Future<({String? bestMoveUci, StockfishScore? score})> evaluateBestMove({
    required String fen,
    required int depth,
  }) async {
    throw UnsupportedError('Stockfish is not supported on this platform.');
  }

  @override
  Future<List<StockfishEngineLine>> analyzePosition({
    required String fen,
    required int depth,
    int multiPv = 3,
  }) async {
    throw UnsupportedError('Stockfish is not supported on this platform.');
  }

  @override
  Future<void> dispose() async {}
}
