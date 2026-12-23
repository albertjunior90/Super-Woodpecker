import '../models/analysis_models.dart';
import 'stockfish_engine_stub.dart'
    if (dart.library.io) 'stockfish_engine_io.dart'
    if (dart.library.js_interop) 'stockfish_engine_web.dart';

/// Cross-platform Stockfish 19 interface (Android/iOS via multistockfish, Web via WASM Worker).
abstract class StockfishEngine {
  Future<void> ensureInitialized();

  /// Evaluates each UCI move in [searchMoves] from [fen] at [depth], returning
  /// scores from the side-to-move's perspective.
  Future<Map<String, StockfishScore>> evaluateMoves({
    required String fen,
    required List<String> searchMoves,
    required int depth,
  });

  /// Evaluates the best legal move in [fen] at [depth] without `searchmoves`
  /// restriction, returning its UCI move and score from the side-to-move's
  /// perspective.
  Future<({String? bestMoveUci, StockfishScore? score})> evaluateBestMove({
    required String fen,
    required int depth,
  });

  /// Analyzes [fen] at [depth] returning up to [multiPv] principal variation
  /// lines with scores from the side-to-move's perspective.
  Future<List<StockfishEngineLine>> analyzePosition({
    required String fen,
    required int depth,
    int multiPv = 3,
  });

  Future<void> dispose();

  factory StockfishEngine() => createPlatformStockfishEngine();
}
