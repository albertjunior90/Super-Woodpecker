import 'dart:convert';
import 'dart:math' as math;

import 'package:chess/chess.dart' as ch;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'chess_uci_utils.dart';

/// Result of running Maia-3 on a single chess position.
class Maia3Evaluation {
  const Maia3Evaluation({
    required this.moveProbabilities,
    required this.winProbability,
  });

  /// Legal moves in standard UCI notation sorted descending by human probability.
  final Map<String, double> moveProbabilities;

  /// Expected score (W + 0.5*D) from White's perspective, matching maia-platform-frontend.
  final double winProbability;
}

/// Runs Maia-3 (`maia3_simplified.onnx`, 600–2600 Elo) on Android, iOS, and Web.
class Maia3Engine {
  static const _assetModelPath = 'assets/models/maia3_simplified.onnx';
  static const _webModelPath = 'assets/assets/models/maia3_simplified.onnx';
  static const _movesJsonPath = 'assets/data/all_moves_maia3.json';
  static const _movesReversedJsonPath =
      'assets/data/all_moves_maia3_reversed.json';

  OrtSession? _session;
  Map<String, int>? _moveToIndex;
  Map<int, String>? _indexToMove;
  Future<void>? _initFuture;

  bool get isReady => _session != null;

  Future<void> ensureInitialized() {
    return _initFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    final movesRaw = await rootBundle.loadString(_movesJsonPath);
    final movesDecoded = jsonDecode(movesRaw) as Map<String, dynamic>;
    _moveToIndex = movesDecoded.map((k, v) => MapEntry(k, (v as num).toInt()));

    final revRaw = await rootBundle.loadString(_movesReversedJsonPath);
    final revDecoded = jsonDecode(revRaw) as Map<String, dynamic>;
    _indexToMove = revDecoded.map(
      (k, v) => MapEntry(int.parse(k), v as String),
    );

    final ort = OnnxRuntime();
    if (kIsWeb) {
      try {
        _session = await ort.createSession(_webModelPath);
      } catch (_) {
        _session = await ort.createSession(_assetModelPath);
      }
    } else {
      _session = await ort.createSessionFromAsset(_assetModelPath);
    }
  }

  /// Evaluates [fen] at [eloSelf] (600–2600) and [eloOppo] (defaults to [eloSelf]).
  Future<Maia3Evaluation> evaluate(
    String fen, {
    required int eloSelf,
    int? eloOppo,
  }) async {
    await ensureInitialized();
    final session = _session!;
    final moveToIndex = _moveToIndex!;
    final indexToMove = _indexToMove!;

    final clampedSelf = eloSelf.clamp(600, 2600).toDouble();
    final clampedOppo = (eloOppo ?? eloSelf).clamp(600, 2600).toDouble();

    final parts = fen.split(' ');
    final isBlack = parts.length > 1 && parts[1] == 'b';
    final whiteOrientedFen = isBlack ? ChessUciUtils.mirrorFen(fen) : fen;

    final boardTokens = ChessUciUtils.boardToMaia3Tokens(whiteOrientedFen);
    final whiteOrientedBoard = ch.Chess.fromFEN(whiteOrientedFen);
    final legalMoves = ChessUciUtils.legalStandardMoves(whiteOrientedBoard);

    final legalIndices = <int>[];
    for (final uci in legalMoves.keys) {
      final idx = moveToIndex[uci];
      if (idx != null) {
        legalIndices.add(idx);
      }
    }

    if (legalIndices.isEmpty) {
      return const Maia3Evaluation(moveProbabilities: {}, winProbability: 0.5);
    }

    final tokensOrt = await OrtValue.fromList(boardTokens, [1, 64, 12]);
    final eloSelfOrt = await OrtValue.fromList(
      Float32List.fromList([clampedSelf]),
      [1],
    );
    final eloOppoOrt = await OrtValue.fromList(
      Float32List.fromList([clampedOppo]),
      [1],
    );

    Map<String, OrtValue>? outputs;
    try {
      outputs = await session.run({
        'tokens': tokensOrt,
        'elo_self': eloSelfOrt,
        'elo_oppo': eloOppoOrt,
      });

      final logitsMoveRaw =
          await outputs['logits_move']!.asFlattenedList();
      final logitsValueRaw =
          await outputs['logits_value']!.asFlattenedList();

      final wdl = logitsValueRaw
          .take(3)
          .map((e) => (e as num).toDouble())
          .toList(growable: false);
      final maxWdl = wdl.reduce(math.max);
      final expL = math.exp(wdl[0] - maxWdl);
      final expD = math.exp(wdl[1] - maxWdl);
      final expW = math.exp(wdl[2] - maxWdl);
      final sumWdl = expL + expD + expW;
      var winProb = (expW + 0.5 * expD) / sumWdl;
      if (isBlack) winProb = 1.0 - winProb;

      final legalLogits = <double>[
        for (final idx in legalIndices) (logitsMoveRaw[idx] as num).toDouble(),
      ];
      final maxLogit = legalLogits.reduce(math.max);
      final expMoves = [for (final l in legalLogits) math.exp(l - maxLogit)];
      final sumExp = expMoves.reduce((a, b) => a + b);

      final unsorted = <MapEntry<String, double>>[];
      for (var i = 0; i < legalIndices.length; i++) {
        var uci = indexToMove[legalIndices[i]]!;
        if (isBlack) {
          uci = ChessUciUtils.mirrorMove(uci);
        }
        unsorted.add(MapEntry(uci, expMoves[i] / sumExp));
      }

      unsorted.sort((a, b) => b.value.compareTo(a.value));
      return Maia3Evaluation(
        moveProbabilities: Map<String, double>.fromEntries(unsorted),
        winProbability: winProb,
      );
    } finally {
      await tokensOrt.dispose();
      await eloSelfOrt.dispose();
      await eloOppoOrt.dispose();
      if (outputs != null) {
        for (final value in outputs.values) {
          await value.dispose();
        }
      }
    }
  }

  Future<void> dispose() async {
    await _session?.close();
    _session = null;
    _initFuture = null;
  }
}
