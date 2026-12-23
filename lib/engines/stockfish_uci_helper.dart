import 'dart:async';

import 'package:chess/chess.dart' as ch;

import '../models/analysis_models.dart';
import 'chess_uci_utils.dart';

/// Parses Stockfish UCI `info ... multipv ... score ... pv <move>` output lines.
class StockfishUciHelper {
  static final _scoreCpRegex = RegExp(r'\bscore cp (-?\d+)\b');
  static final _scoreMateRegex = RegExp(r'\bscore mate (-?\d+)\b');
  static final _pvRegex = RegExp(r'\bpv ([a-h][1-8][a-h][1-8][qrbn]?)\b');
  static final _pvTailRegex = RegExp(
    r'\bpv ((?:[a-h][1-8][a-h][1-8][qrbn]?\s*)+)$',
  );
  static final _multiPvRegex = RegExp(r'\bmultipv (\d+)\b');
  static final _bestMoveRegex = RegExp(
    r'^bestmove ([a-h][1-8][a-h][1-8][qrbn]?)\b',
  );
  static final _depthRegex = RegExp(r'\bdepth (\d+)\b');

  static void parseInfoLine(
    String line,
    Map<String, (int depth, StockfishScore score)> bestByMove,
  ) {
    if (!line.startsWith('info ') || !line.contains(' pv ')) return;
    if (line.contains('lowerbound') || line.contains('upperbound')) return;

    final pvMatch = _pvRegex.firstMatch(line);
    if (pvMatch == null) return;
    final move = pvMatch.group(1)!;
    final depth = int.tryParse(_depthRegex.firstMatch(line)?.group(1) ?? '0') ?? 0;

    StockfishScore? score;
    final mateMatch = _scoreMateRegex.firstMatch(line);
    if (mateMatch != null) {
      score = StockfishScore(mate: int.parse(mateMatch.group(1)!));
    } else {
      final cpMatch = _scoreCpRegex.firstMatch(line);
      if (cpMatch != null) {
        score = StockfishScore(cp: int.parse(cpMatch.group(1)!));
      }
    }
    if (score == null) return;

    final existing = bestByMove[move];
    if (existing == null || depth >= existing.$1) {
      bestByMove[move] = (depth, score);
    }
  }

  static StockfishScore? parseSingleMoveBestScore(List<String> lines) {
    int bestDepth = -1;
    StockfishScore? bestScore;
    for (final line in lines) {
      if (!line.startsWith('info ')) continue;
      final depth =
          int.tryParse(_depthRegex.firstMatch(line)?.group(1) ?? '0') ?? 0;
      StockfishScore? score;
      final mateMatch = _scoreMateRegex.firstMatch(line);
      if (mateMatch != null) {
        score = StockfishScore(mate: int.parse(mateMatch.group(1)!));
      } else {
        final cpMatch = _scoreCpRegex.firstMatch(line);
        if (cpMatch != null) {
          score = StockfishScore(cp: int.parse(cpMatch.group(1)!));
        }
      }
      if (score != null && depth >= bestDepth) {
        bestDepth = depth;
        bestScore = score;
      }
    }
    return bestScore;
  }

  static String? parseBestMoveUci(List<String> lines) {
    for (final line in lines.reversed) {
      final match = _bestMoveRegex.firstMatch(line);
      if (match != null) return match.group(1);
    }
    return null;
  }

  /// Returns an immediate terminal [StockfishScore] when [uci] from [fen]
  /// delivers checkmate, stalemate, or insufficient material; otherwise null.
  static StockfishScore? terminalScoreAfterMove(String fen, String uci) {
    final board = ch.Chess.fromFEN(fen);
    final move = ChessUciUtils.legalStandardMoves(board)[uci];
    if (move == null) return null;
    final after = ch.Chess.fromFEN(fen)..make_move(move);
    if (after.in_checkmate) return const StockfishScore(mate: 1);
    if (after.in_stalemate || after.insufficient_material) {
      return const StockfishScore(cp: 0);
    }
    return null;
  }

  static StockfishScore invert(StockfishScore score) {
    if (score.mate != null) {
      return StockfishScore(mate: -score.mate!);
    }
    return StockfishScore(cp: -(score.cp ?? 0));
  }

  /// Parses UCI `info ...` lines into up to [multiPv] principal variation lines,
  /// keeping the deepest evaluation for each `multipv` slot.
  static List<StockfishEngineLine> parseMultiPvLines(List<String> lines) {
    final bestByPv = <int, StockfishEngineLine>{};

    for (final line in lines) {
      if (!line.startsWith('info ') || !line.contains(' pv ')) continue;
      if (line.contains('lowerbound') || line.contains('upperbound')) continue;

      final pvMatch = _pvTailRegex.firstMatch(line);
      if (pvMatch == null) continue;

      final pvUci = pvMatch
          .group(1)!
          .trim()
          .split(RegExp(r'\s+'))
          .where((m) => m.isNotEmpty)
          .toList(growable: false);
      if (pvUci.isEmpty) continue;

      final depth =
          int.tryParse(_depthRegex.firstMatch(line)?.group(1) ?? '0') ?? 0;
      final multiPv =
          int.tryParse(_multiPvRegex.firstMatch(line)?.group(1) ?? '1') ?? 1;

      StockfishScore? score;
      final mateMatch = _scoreMateRegex.firstMatch(line);
      if (mateMatch != null) {
        score = StockfishScore(mate: int.parse(mateMatch.group(1)!));
      } else {
        final cpMatch = _scoreCpRegex.firstMatch(line);
        if (cpMatch != null) {
          score = StockfishScore(cp: int.parse(cpMatch.group(1)!));
        }
      }
      if (score == null) continue;

      final existing = bestByPv[multiPv];
      if (existing == null || depth >= existing.depth) {
        bestByPv[multiPv] = StockfishEngineLine(
          multiPv: multiPv,
          depth: depth,
          score: score,
          pvUci: pvUci,
        );
      }
    }

    final sorted = bestByPv.values.toList()
      ..sort((a, b) => a.multiPv.compareTo(b.multiPv));
    return sorted;
  }
}

/// Runs a serialized UCI command and waits for [waitForPrefix].
class UciCommandRunner {
  static Future<List<String>> sendAndWait(
    void Function(String) sendLine,
    Stream<String> stdoutLines,
    List<String> commands,
    String waitForPrefix, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final completer = Completer<List<String>>();
    final collected = <String>[];
    late final StreamSubscription<String> sub;

    sub = stdoutLines.listen((line) {
      collected.add(line);
      if (line.startsWith(waitForPrefix) && !completer.isCompleted) {
        completer.complete(collected);
      }
    });

    for (final cmd in commands) {
      sendLine(cmd);
    }

    try {
      return await completer.future.timeout(timeout);
    } finally {
      await sub.cancel();
    }
  }
}
