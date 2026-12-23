import 'dart:async';
import 'dart:js_interop';

import 'package:chess/chess.dart' as ch;
import 'package:web/web.dart' as web;

import '../models/analysis_models.dart';
import 'chess_uci_utils.dart';
import 'stockfish_engine.dart';
import 'stockfish_uci_helper.dart';

StockfishEngine createPlatformStockfishEngine() => _WebStockfishEngine();

/// Stockfish 19 WASM Web Worker engine implementation for Flutter Web.
class _WebStockfishEngine implements StockfishEngine {
  web.Worker? _worker;
  final _stdoutController = StreamController<String>.broadcast();
  Future<void>? _initFuture;
  Future<void> _serialLock = Future.value();

  @override
  Future<void> ensureInitialized() {
    return _initFuture ??= _init();
  }

  Future<void> _init() async {
    final worker = web.Worker('stockfish/stockfish-19-lite-single.js'.toJS);
    worker.onmessage = ((web.MessageEvent event) {
      final data = event.data;
      if (data.isA<JSString>()) {
        final line = (data as JSString).toDart;
        _stdoutController.add(line);
      }
    }).toJS;
    _worker = worker;

    await UciCommandRunner.sendAndWait(
      (cmd) => worker.postMessage(cmd.toJS),
      _stdoutController.stream,
      ['uci', 'setoption name UCI_Chess960 value false', 'isready'],
      'readyok',
      timeout: const Duration(seconds: 45),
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
      final worker = _worker!;
      final uniqueMoves = searchMoves.toSet().toList(growable: false);
      final bestByMove = <String, (int depth, StockfishScore score)>{};

      final lines = await UciCommandRunner.sendAndWait(
        (cmd) => worker.postMessage(cmd.toJS),
        _stdoutController.stream,
        [
          'setoption name MultiPV value ${uniqueMoves.length}',
          'position fen $fen',
          'go depth $depth searchmoves ${uniqueMoves.join(' ')}',
        ],
        'bestmove',
        timeout: const Duration(seconds: 45),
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
          (cmd) => worker.postMessage(cmd.toJS),
          _stdoutController.stream,
          [
            'setoption name MultiPV value 1',
            'position fen ${after.fen}',
            'go depth ${(depth - 1).clamp(4, 18)}',
          ],
          'bestmove',
          timeout: const Duration(seconds: 30),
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
      final worker = _worker!;
      final lines = await UciCommandRunner.sendAndWait(
        (cmd) => worker.postMessage(cmd.toJS),
        _stdoutController.stream,
        [
          'setoption name MultiPV value 1',
          'position fen $fen',
          'go depth $depth',
        ],
        'bestmove',
        timeout: const Duration(seconds: 45),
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
      final worker = _worker!;
      final clampedMultiPv = multiPv.clamp(1, 5);
      final lines = await UciCommandRunner.sendAndWait(
        (cmd) => worker.postMessage(cmd.toJS),
        _stdoutController.stream,
        [
          'setoption name MultiPV value $clampedMultiPv',
          'position fen $fen',
          'go depth $depth',
        ],
        'bestmove',
        timeout: const Duration(seconds: 45),
      );

      return StockfishUciHelper.parseMultiPvLines(lines);
    });
  }

  @override
  Future<void> dispose() async {
    _worker?.terminate();
    _worker = null;
    _initFuture = null;
    await _stdoutController.close();
  }
}
