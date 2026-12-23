import 'dart:async';
import 'dart:io';

import 'package:chess/chess.dart' as ch;
import 'package:multistockfish/multistockfish.dart';

import '../models/analysis_models.dart';
import 'chess_uci_utils.dart';
import 'stockfish_engine.dart';
import 'stockfish_uci_helper.dart';

StockfishEngine createPlatformStockfishEngine() => _IoStockfishEngine();

/// Stockfish 19 engine implementation for Android and iOS using `multistockfish`.
class _IoStockfishEngine implements StockfishEngine {
  Stockfish? _engine;
  Future<void>? _initFuture;
  Future<void> _serialLock = Future.value();

  @override
  Future<void> ensureInitialized() {
    return _initFuture ??= _init();
  }

  Future<void> _init() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      throw UnsupportedError(
        'Native Stockfish 19 solo está compilado para Android e iOS.',
      );
    }
    _engine = await Stockfish.create(flavor: StockfishFlavor.light);
    await UciCommandRunner.sendAndWait(
      (cmd) => _engine!.stdin = cmd,
      _engine!.stdout,
      ['uci', 'setoption name UCI_Chess960 value false', 'isready'],
      'readyok',
    );
  }

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialLock = _serialLock.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  Future<Map<String, StockfishScore>> evaluateMoves({
    required String fen,
    required List<String> searchMoves,
    required int depth,
  }) async {
    if (searchMoves.isEmpty) return const {};
    await ensureInitialized();

    return _synchronized(() async {
      final uniqueMoves = searchMoves.toSet().toList(growable: false);
      final engine = _engine!;

      final bestByMove = <String, (int depth, StockfishScore score)>{};
      final lines = await UciCommandRunner.sendAndWait(
        (cmd) => engine.stdin = cmd,
        engine.stdout,
        [
          'setoption name MultiPV value ${uniqueMoves.length}',
          'position fen $fen',
          'go depth $depth searchmoves ${uniqueMoves.join(' ')}',
        ],
        'bestmove',
        timeout: const Duration(seconds: 40),
      );

      for (final line in lines) {
        StockfishUciHelper.parseInfoLine(line, bestByMove);
      }

      final result = <String, StockfishScore>{
        for (final entry in bestByMove.entries) entry.key: entry.value.$2,
      };

      final board = ch.Chess.fromFEN(fen);
      final legal = ChessUciUtils.legalStandardMoves(board);
      for (final uci in uniqueMoves) {
        if (result.containsKey(uci)) continue;
        final terminal = StockfishUciHelper.terminalScoreAfterMove(fen, uci);
        if (terminal != null) {
          result[uci] = terminal;
          continue;
        }
        final move = legal[uci];
        if (move == null) continue;
        final after = ch.Chess.fromFEN(fen)..make_move(move);

        final subLines = await UciCommandRunner.sendAndWait(
          (cmd) => engine.stdin = cmd,
          engine.stdout,
          [
            'setoption name MultiPV value 1',
            'position fen ${after.fen}',
            'go depth ${(depth - 1).clamp(4, 18)}',
          ],
          'bestmove',
          timeout: const Duration(seconds: 25),
        );
        final oppScore = StockfishUciHelper.parseSingleMoveBestScore(subLines);
        if (oppScore != null) {
          result[uci] = StockfishUciHelper.invert(oppScore);
        }
      }

      return result;
    });
  }

  @override
  Future<({String? bestMoveUci, StockfishScore? score})> evaluateBestMove({
    required String fen,
    required int depth,
  }) async {
    await ensureInitialized();

    return _synchronized(() async {
      final engine = _engine!;
      final lines = await UciCommandRunner.sendAndWait(
        (cmd) => engine.stdin = cmd,
        engine.stdout,
        [
          'setoption name MultiPV value 1',
          'position fen $fen',
          'go depth $depth',
        ],
        'bestmove',
        timeout: const Duration(seconds: 40),
      );

      final bestMoveUci = StockfishUciHelper.parseBestMoveUci(lines);
      var score = StockfishUciHelper.parseSingleMoveBestScore(lines);
      if (score == null && bestMoveUci != null) {
        score = StockfishUciHelper.terminalScoreAfterMove(fen, bestMoveUci);
      }
      return (bestMoveUci: bestMoveUci, score: score);
    });
  }

  @override
  Future<List<StockfishEngineLine>> analyzePosition({
    required String fen,
    required int depth,
    int multiPv = 3,
  }) async {
    final board = ch.Chess.fromFEN(fen);
    if (board.game_over) return const [];
    await ensureInitialized();

    return _synchronized(() async {
      final engine = _engine!;
      final clampedMultiPv = multiPv.clamp(1, 5);
      final lines = await UciCommandRunner.sendAndWait(
        (cmd) => engine.stdin = cmd,
        engine.stdout,
        [
          'setoption name MultiPV value $clampedMultiPv',
          'position fen $fen',
          'go depth $depth',
        ],
        'bestmove',
        timeout: const Duration(seconds: 40),
      );

      return StockfishUciHelper.parseMultiPvLines(lines);
    });
  }

  @override
  Future<void> dispose() async {
    final engine = _engine;
    _engine = null;
    _initFuture = null;
    if (engine != null) {
      await engine.dispose();
    }
  }
}
