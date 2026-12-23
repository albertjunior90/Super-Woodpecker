import 'dart:async';
import 'dart:math' as math;

import 'package:chess/chess.dart' as ch;
import 'package:flutter/material.dart';

import '../engines/chess_uci_utils.dart';
import '../engines/stockfish_uci_helper.dart';
import '../models/analysis_models.dart';
import '../models/chess_game.dart';
import '../models/collection_models.dart';
import '../services/game_analyzer.dart';
import '../state/app_controller.dart';
import '../widgets/interactive_chess_board.dart';
import 'analysis_settings_sheet.dart';
import 'collect_game_sheet.dart';

class GameReviewScreen extends StatefulWidget {
  const GameReviewScreen({
    super.key,
    required this.controller,
    required this.game,
    this.collectionId,
    this.collectionGameIndex,
    this.initialMistakeIndex = 0,
    this.autoStartReview = false,
  });

  final AppController controller;
  final ChessGameSummary game;
  final String? collectionId;
  final int? collectionGameIndex;
  final int initialMistakeIndex;
  final bool autoStartReview;

  @override
  State<GameReviewScreen> createState() => _GameReviewScreenState();
}

class _GameReviewScreenState extends State<GameReviewScreen> {
  late final String _initialFen;
  late final List<ParsedGamePly> _plies;

  int _currentPlyIndex = 0; // 0 = initial position, 1..N = after ply i
  bool _isAnalyzing = false;
  bool _cancelRequested = false;
  AnalysisProgress? _progress;
  String? _analysisError;
  GameAnalysisResult? _analysis;

  // Interactive "Revisar los errores" state
  bool _reviewMode = false;
  int _mistakeCursor = 0;
  bool _solvedCurrentMistake = false;
  bool _showSolutionArrows = false;
  bool _isEvaluatingReviewMove = false;
  int _reviewEvaluationSeq = 0;
  final Map<String, StockfishScore?> _positionBestScoreCache = {};
  String? _reviewFeedback;
  bool? _reviewFeedbackPositive;
  String? _solvedFen;
  String? _solvedMoveFrom;
  String? _solvedMoveTo;
  ParsedGamePly? _solvedPly;

  // Lichess-style off-book variation & live Stockfish analysis state
  final List<ParsedGamePly> _variationPlies = [];
  int _variationCursor = 0;
  bool _stockfishAnalysisEnabled = false;
  bool _isEvaluatingPosition = false;
  String? _liveStockfishError;
  int _liveStockfishSeq = 0;
  Timer? _liveStockfishDebounce;
  final Map<String, List<StockfishEngineLine>> _positionLinesCache = {};

  @override
  void initState() {
    super.initState();
    final parsed = ChessUciUtils.parsePgn(widget.game.pgn);
    _initialFen = parsed.initialFen;
    _plies = parsed.plies;
    _analysis = widget.controller.getCachedAnalysis(widget.game);

    if (widget.autoStartReview) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_analysis == null) {
          _runAnalysis(autoEnterReview: true);
        } else if (_analysis!.userMistakes.isNotEmpty) {
          _startReviewMistakes(initialMistakeIndex: widget.initialMistakeIndex);
        }
      });
    }
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _liveStockfishDebounce?.cancel();
    super.dispose();
  }

  bool get _isInVariation => !_reviewMode && _variationPlies.isNotEmpty;

  bool get _isViewingVariationMove =>
      !_reviewMode &&
      _variationCursor > 0 &&
      _variationCursor <= _variationPlies.length;

  String get _displayFen {
    if (_reviewMode && _solvedCurrentMistake && _solvedFen != null) {
      return _solvedFen!;
    }
    if (_isViewingVariationMove) {
      return _variationPlies[_variationCursor - 1].fenAfter;
    }
    if (_currentPlyIndex == 0) return _initialFen;
    return _plies[_currentPlyIndex - 1].fenAfter;
  }

  (String? from, String? to) get _lastMoveSquares {
    if (_reviewMode && _solvedCurrentMistake) {
      return (_solvedMoveFrom, _solvedMoveTo);
    }
    if (_isViewingVariationMove) {
      final p = _variationPlies[_variationCursor - 1];
      return (p.fromSquare, p.toSquare);
    }
    if (_currentPlyIndex == 0) return (null, null);
    final p = _plies[_currentPlyIndex - 1];
    return (p.fromSquare, p.toSquare);
  }

  String _liveCacheKey(String fen, int depth) => '$fen|$depth|3';

  List<StockfishEngineLine>? get _currentLiveLines {
    if (_reviewMode || !_stockfishAnalysisEnabled) return null;
    final depth = widget.controller.analysisConfig.stockfishDepth;
    return _positionLinesCache[_liveCacheKey(_displayFen, depth)];
  }

  void _triggerLiveStockfishAnalysis({bool immediate = false}) {
    _liveStockfishDebounce?.cancel();
    if (_reviewMode || !_stockfishAnalysisEnabled || _isAnalyzing) {
      if (_isEvaluatingPosition) {
        setState(() => _isEvaluatingPosition = false);
      }
      return;
    }

    final fen = _displayFen;
    final depth = widget.controller.analysisConfig.stockfishDepth;
    final cacheKey = _liveCacheKey(fen, depth);
    if (_positionLinesCache.containsKey(cacheKey)) {
      if (_isEvaluatingPosition || _liveStockfishError != null) {
        setState(() {
          _isEvaluatingPosition = false;
          _liveStockfishError = null;
        });
      }
      return;
    }

    final seq = ++_liveStockfishSeq;
    setState(() {
      _isEvaluatingPosition = true;
      _liveStockfishError = null;
    });

    Future<void> runSearch() async {
      try {
        final lines = await widget.controller.analyzePositionWithStockfish(
          fen,
          multiPv: 3,
        );
        if (!mounted || seq != _liveStockfishSeq) return;
        setState(() {
          _positionLinesCache[cacheKey] = lines;
          _isEvaluatingPosition = false;
          _liveStockfishError = null;
        });
      } catch (e) {
        if (!mounted || seq != _liveStockfishSeq) return;
        setState(() {
          _isEvaluatingPosition = false;
          _liveStockfishError = e.toString();
        });
      }
    }

    if (immediate) {
      runSearch();
    } else {
      _liveStockfishDebounce = Timer(
        const Duration(milliseconds: 120),
        runSearch,
      );
    }
  }

  void _goToPly(int plyIndex, {bool exitReview = true}) {
    final clamped = plyIndex.clamp(0, _plies.length);
    setState(() {
      if (exitReview) {
        _reviewMode = false;
        _showSolutionArrows = false;
        _isEvaluatingReviewMove = false;
        _reviewEvaluationSeq++;
        _reviewFeedback = null;
        _solvedCurrentMistake = false;
        _solvedFen = null;
        _solvedPly = null;
      }
      _variationPlies.clear();
      _variationCursor = 0;
      _currentPlyIndex = clamped;
    });
    _triggerLiveStockfishAnalysis();
  }

  void _stepBackward() {
    if (_reviewMode) {
      _goToPly(_currentPlyIndex - 1);
      return;
    }
    if (_variationCursor > 0) {
      setState(() => _variationCursor--);
      _triggerLiveStockfishAnalysis();
      return;
    }
    if (_currentPlyIndex > 0) {
      _goToPly(_currentPlyIndex - 1);
    }
  }

  void _stepForward() {
    if (_reviewMode) {
      _goToPly(_currentPlyIndex + 1);
      return;
    }
    if (_variationPlies.isNotEmpty) {
      if (_variationCursor < _variationPlies.length) {
        setState(() => _variationCursor++);
        _triggerLiveStockfishAnalysis();
      }
      return;
    }
    if (_currentPlyIndex < _plies.length) {
      _goToPly(_currentPlyIndex + 1);
    }
  }

  void _stepToEnd() {
    if (!_reviewMode && _variationPlies.isNotEmpty) {
      setState(() => _variationCursor = _variationPlies.length);
      _triggerLiveStockfishAnalysis();
      return;
    }
    _goToPly(_plies.length);
  }

  void _selectVariationIndex(int index) {
    setState(() {
      _variationCursor = index.clamp(0, _variationPlies.length);
    });
    _triggerLiveStockfishAnalysis();
  }

  void _clearVariation() {
    setState(() {
      _variationPlies.clear();
      _variationCursor = 0;
    });
    _triggerLiveStockfishAnalysis();
  }

  ParsedGamePly? _buildNextPly(String fen, String standardUci, int nextPlyNum) {
    final board = ch.Chess.fromFEN(fen);
    final move = ChessUciUtils.legalStandardMoves(board)[standardUci];
    if (move == null) return null;

    final side = ChessUciUtils.toSide(board.turn);
    final moveNumber = board.move_number;
    final san = ChessUciUtils.sanForMove(fen, move);
    board.make_move(move);

    return ParsedGamePly(
      ply: nextPlyNum,
      moveNumber: moveNumber,
      side: side,
      uci: standardUci,
      san: san,
      fromSquare: move.fromAlgebraic,
      toSquare: move.toAlgebraic,
      promotion: move.promotion?.name,
      fenBefore: fen,
      fenAfter: board.fen,
      inCheckAfter: board.in_check,
    );
  }

  void _onExplorationMovePlayed(String standardUci) {
    if (_reviewMode) return;
    final fen = _displayFen;

    // Matching the next mainline move when at the anchor position advances along the game.
    if (!_isInVariation &&
        _variationCursor == 0 &&
        _currentPlyIndex < _plies.length &&
        _plies[_currentPlyIndex].uci == standardUci) {
      _goToPly(_currentPlyIndex + 1);
      return;
    }

    // Matching the next already-recorded variation move advances along the variation.
    if (_variationCursor < _variationPlies.length &&
        _variationPlies[_variationCursor].uci == standardUci) {
      setState(() {
        _variationCursor++;
        _stockfishAnalysisEnabled = true;
      });
      _triggerLiveStockfishAnalysis(immediate: true);
      return;
    }

    final nextPlyNum = _currentPlyIndex + _variationCursor + 1;
    final parsedMove = _buildNextPly(fen, standardUci, nextPlyNum);
    if (parsedMove == null) return;

    setState(() {
      if (_variationCursor < _variationPlies.length) {
        _variationPlies.removeRange(_variationCursor, _variationPlies.length);
      }
      _variationPlies.add(parsedMove);
      _variationCursor = _variationPlies.length;
      _stockfishAnalysisEnabled = true;
    });
    _triggerLiveStockfishAnalysis(immediate: true);
  }

  void _playPvMoves(List<String> pvUci, int count) {
    if (_reviewMode || pvUci.isEmpty || count <= 0) return;
    var fen = _displayFen;
    final toAppend = <ParsedGamePly>[];
    var cursor = _variationCursor;
    var anchor = _currentPlyIndex;

    // If starting at mainline and first moves match mainline, follow them first?
    // Keeping them as variation moves from the current position lets users
    // compare and step back easily inside the Stockfish sequence.
    if (_variationCursor < _variationPlies.length) {
      _variationPlies.removeRange(_variationCursor, _variationPlies.length);
    }

    for (var i = 0; i < count && i < pvUci.length; i++) {
      final parsed = _buildNextPly(fen, pvUci[i], anchor + cursor + 1);
      if (parsed == null) break;
      toAppend.add(parsed);
      fen = parsed.fenAfter;
      cursor++;
    }

    if (toAppend.isEmpty) return;

    setState(() {
      _variationPlies.addAll(toAppend);
      _variationCursor = _variationPlies.length;
      _stockfishAnalysisEnabled = true;
    });
    _triggerLiveStockfishAnalysis(immediate: true);
  }

  void _enterVariationFromSolvedMistake({String? extraMoveUci}) {
    final solved = _solvedPly;
    if (solved == null) return;

    final mistakeAnchor = solved.ply - 1;
    final nextVariation = <ParsedGamePly>[solved];
    if (extraMoveUci != null) {
      final extra = _buildNextPly(
        solved.fenAfter,
        extraMoveUci,
        solved.ply + 1,
      );
      if (extra != null) {
        nextVariation.add(extra);
      }
    }

    setState(() {
      _reviewMode = false;
      _showSolutionArrows = false;
      _isEvaluatingReviewMove = false;
      _reviewEvaluationSeq++;
      _reviewFeedback = null;
      _solvedCurrentMistake = false;
      _solvedFen = null;
      _solvedPly = null;
      _currentPlyIndex = mistakeAnchor;
      _variationPlies
        ..clear()
        ..addAll(nextVariation);
      _variationCursor = _variationPlies.length;
      _stockfishAnalysisEnabled = true;
    });
    _triggerLiveStockfishAnalysis(immediate: true);
  }

  Future<void> _runAnalysis({
    bool forceRefresh = false,
    bool autoEnterReview = false,
  }) async {
    setState(() {
      _isAnalyzing = true;
      _cancelRequested = false;
      _analysisError = null;
      _progress = null;
    });

    try {
      final result = await widget.controller.analyzeGame(
        widget.game,
        forceRefresh: forceRefresh,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        isCancelled: () => _cancelRequested,
      );
      if (mounted) {
        setState(() {
          _analysis = result;
          _isAnalyzing = false;
        });
        if (autoEnterReview && result.userMistakes.isNotEmpty) {
          _startReviewMistakes(initialMistakeIndex: widget.initialMistakeIndex);
        }
      }
    } on AnalysisCancelledException {
      if (mounted) {
        setState(() {
          _isAnalyzing = false;
          _progress = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isAnalyzing = false;
          _analysisError = e.toString();
        });
      }
    }
  }

  GameCollection? get _activeCollection => widget.collectionId == null
      ? null
      : widget.controller.getCollectionById(widget.collectionId!);

  bool get _isInCollectionMode =>
      _activeCollection != null && widget.collectionGameIndex != null;

  void _syncCollectionProgress() {
    if (!_isInCollectionMode) return;
    widget.controller.setCollectionProgress(
      widget.collectionId!,
      gameIndex: widget.collectionGameIndex!,
      mistakeIndex: _mistakeCursor,
    );
  }

  Future<void> _completeCollectionGameAndAdvance() async {
    if (!_isInCollectionMode) return;
    final res = await widget.controller.completeCollectionGameReview(
      widget.collectionId!,
      widget.collectionGameIndex!,
    );
    if (!mounted) return;
    final col = res.collection;
    if (col == null) {
      Navigator.of(context).pop();
      return;
    }

    if (res.cycleCompleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '¡Completaste toda la colección "${col.name}"! Ciclos completados: ${col.completedCycles}.',
          ),
        ),
      );
      Navigator.of(context).pop();
      return;
    }

    final nextIdx = res.nextGameIndex;
    if (nextIdx != null && nextIdx < col.games.length) {
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => GameReviewScreen(
            controller: widget.controller,
            game: col.games[nextIdx],
            collectionId: col.id,
            collectionGameIndex: nextIdx,
            initialMistakeIndex: 0,
            autoStartReview: true,
          ),
        ),
      );
    }
  }

  Future<void> _openCollectSheet() async {
    final msg = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CollectGameSheet(
        controller: widget.controller,
        game: widget.game,
      ),
    );
    if (!mounted || msg == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _startReviewMistakes({int initialMistakeIndex = 0}) {
    final mistakes = _analysis?.userMistakes ?? const [];
    if (mistakes.isEmpty) return;
    _liveStockfishDebounce?.cancel();
    final clampedCursor = initialMistakeIndex.clamp(0, mistakes.length - 1);
    setState(() {
      _reviewMode = true;
      _variationPlies.clear();
      _variationCursor = 0;
      _isEvaluatingPosition = false;
      _mistakeCursor = clampedCursor;
    });
    _loadCurrentMistake();
    _syncCollectionProgress();
  }

  void _loadCurrentMistake() {
    final mistake = _analysis!.userMistakes[_mistakeCursor];
    setState(() {
      _currentPlyIndex = mistake.ply - 1;
      _solvedCurrentMistake = false;
      _isEvaluatingReviewMove = false;
      _reviewEvaluationSeq++;
      _solvedFen = null;
      _solvedMoveFrom = null;
      _solvedMoveTo = null;
      _solvedPly = null;
      _showSolutionArrows = false;
      _reviewFeedback =
          'Jugaste ${mistake.playedSan} (${(mistake.playedProbability * 100).toStringAsFixed(1)}% en Maia ${widget.controller.analysisConfig.maiaElo}). Encuentra una jugada esperada por Maia o con evaluación > +3 en Stockfish 19 (salvo mate forzado).';
      _reviewFeedbackPositive = null;
    });
  }

  Future<void> _onBoardMovePlayed(String standardUci) async {
    if (!_reviewMode) {
      _onExplorationMovePlayed(standardUci);
      return;
    }
    if (_solvedCurrentMistake) {
      _enterVariationFromSolvedMistake(extraMoveUci: standardUci);
      return;
    }
    await _onReviewMovePlayed(standardUci);
  }

  Future<void> _onReviewMovePlayed(String standardUci) async {
    if (!_reviewMode ||
        _analysis == null ||
        _solvedCurrentMistake ||
        _isEvaluatingReviewMove) {
      return;
    }
    final mistake = _analysis!.userMistakes[_mistakeCursor];
    final board = ch.Chess.fromFEN(mistake.fenBefore);
    final move = ChessUciUtils.legalStandardMoves(board)[standardUci];
    if (move == null) return;

    final playedSan = ChessUciUtils.sanForMove(mistake.fenBefore, move);
    final matchedCandidate = mistake.maiaCandidatesInPercentage.where(
      (c) => c.uci == standardUci,
    );

    if (matchedCandidate.isNotEmpty) {
      final cand = matchedCandidate.first;
      final solvedPly = _buildNextPly(mistake.fenBefore, standardUci, mistake.ply);
      board.make_move(move);
      setState(() {
        _solvedCurrentMistake = true;
        _solvedFen = board.fen;
        _solvedMoveFrom = move.fromAlgebraic;
        _solvedMoveTo = move.toAlgebraic;
        _solvedPly = solvedPly;
        _showSolutionArrows = true;
        _reviewFeedbackPositive = true;
        _reviewFeedback =
            '¡Correcto! $playedSan está dentro del porcentaje de Maia (${(cand.probability * 100).toStringAsFixed(1)}%, Stockfish: ${cand.stockfishScore?.displayLabel ?? "--"}).';
      });
      return;
    }

    if (standardUci == mistake.playedUci) {
      setState(() {
        _reviewFeedbackPositive = false;
        _reviewFeedback =
            'Esa es la jugada errónea de la partida ($playedSan). Intenta otra jugada.';
      });
      return;
    }

    final seq = ++_reviewEvaluationSeq;
    final cfg = widget.controller.analysisConfig;
    final cacheKey = '${mistake.fenBefore}|${cfg.stockfishDepth}';
    final hasCachedBest = _positionBestScoreCache.containsKey(cacheKey);
    final cachedBest = _positionBestScoreCache[cacheKey];

    setState(() {
      _isEvaluatingReviewMove = true;
      _reviewFeedbackPositive = null;
      _reviewFeedback = 'Evaluando $playedSan con Stockfish 19...';
    });

    try {
      final eval = await widget.controller.evaluateReviewProposal(
        mistake: mistake,
        proposedUci: standardUci,
        cachedPositionBestScore: cachedBest,
        hasCachedPositionBestScore: hasCachedBest,
      );
      if (!mounted || seq != _reviewEvaluationSeq) return;

      if (eval.resolvedPositionBestScore) {
        _positionBestScoreCache[cacheKey] = eval.positionBestScore;
      }

      if (eval.accepted) {
        final solvedPly = _buildNextPly(
          mistake.fenBefore,
          standardUci,
          mistake.ply,
        );
        board.make_move(move);
        final score = eval.proposedScore!;
        final successMsg = score.mate != null && score.mate! > 0
            ? '¡Correcto! $playedSan fuerza mate (${score.displayLabel}) según Stockfish 19.'
            : '¡Correcto! $playedSan alcanza ${score.displayLabel} en Stockfish 19 (> +3.00).';
        setState(() {
          _isEvaluatingReviewMove = false;
          _solvedCurrentMistake = true;
          _solvedFen = board.fen;
          _solvedMoveFrom = move.fromAlgebraic;
          _solvedMoveTo = move.toAlgebraic;
          _solvedPly = solvedPly;
          _showSolutionArrows = true;
          _reviewFeedbackPositive = true;
          _reviewFeedback = successMsg;
        });
        return;
      }

      final String rejectMsg;
      if (eval.rejectedDueToForcedMate) {
        rejectMsg =
            '$playedSan evalúa ${eval.proposedScore?.displayLabel ?? "--"} en Stockfish 19, pero hay un mate forzado (${eval.forcedMateScore?.displayLabel ?? "#"}). Encuentra el mate o una jugada esperada por Maia.';
      } else if (eval.proposedScore != null) {
        rejectMsg =
            '$playedSan está fuera de las jugadas esperadas por Maia ${cfg.maiaElo} (Stockfish 19: ${eval.proposedScore!.displayLabel}). Prueba otra o pulsa "Ver solución".';
      } else {
        rejectMsg =
            '$playedSan está fuera de las jugadas esperadas por Maia ${cfg.maiaElo}. Prueba otra o pulsa "Ver solución".';
      }

      setState(() {
        _isEvaluatingReviewMove = false;
        _reviewFeedbackPositive = false;
        _reviewFeedback = rejectMsg;
      });
    } catch (_) {
      if (!mounted || seq != _reviewEvaluationSeq) return;
      setState(() {
        _isEvaluatingReviewMove = false;
        _reviewFeedbackPositive = false;
        _reviewFeedback =
            '$playedSan está fuera de las jugadas esperadas por Maia ${cfg.maiaElo} y no se pudo verificar con Stockfish 19.';
      });
    }
  }

  List<BoardArrow> _buildArrows() {
    if (_reviewMode && _analysis != null && _analysis!.userMistakes.isNotEmpty) {
      final mistake = _analysis!.userMistakes[_mistakeCursor];
      if (_showSolutionArrows) {
        return [
          for (var i = 0;
              i < mistake.maiaCandidatesInPercentage.length && i < 3;
              i++)
            BoardArrow(
              from: mistake.maiaCandidatesInPercentage[i].uci.substring(0, 2),
              to: mistake.maiaCandidatesInPercentage[i].uci.substring(2, 4),
              color: i == 0
                  ? const Color(0xDD4CAF50)
                  : const Color(0x884CAF50),
              scale: i == 0 ? 1.0 : 0.72,
            ),
        ];
      }
      return const [];
    }

    if (!_reviewMode && _stockfishAnalysisEnabled) {
      final liveLines = _currentLiveLines;
      if (liveLines != null && liveLines.isNotEmpty) {
        return [
          for (var i = 0; i < liveLines.length && i < 2; i++)
            if (liveLines[i].pvUci.isNotEmpty)
              BoardArrow(
                from: liveLines[i].pvUci.first.substring(0, 2),
                to: liveLines[i].pvUci.first.substring(2, 4),
                color: i == 0
                    ? const Color(0xDD4CAF50)
                    : const Color(0x664CAF50),
                scale: i == 0 ? 1.0 : 0.72,
              ),
        ];
      }
    }

    if (!_reviewMode &&
        !_isViewingVariationMove &&
        _analysis != null &&
        _currentPlyIndex > 0) {
      final analyzed = _analysis!.analyzedMoves
          .where((m) => m.ply == _currentPlyIndex)
          .firstOrNull;
      if (analyzed != null &&
          analyzed.side == widget.game.userSide &&
          analyzed.bestCandidateUci != null) {
        return [
          BoardArrow(
            from: analyzed.bestCandidateUci!.substring(0, 2),
            to: analyzed.bestCandidateUci!.substring(2, 4),
            color: analyzed.isMistake
                ? const Color(0xDD4CAF50)
                : const Color(0xAA5CAEFF),
            scale: 0.9,
          ),
        ];
      }
    }
    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 900;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final cfg = widget.controller.analysisConfig;
        final isCollected = widget.controller.isGameInAnyCollection(widget.game);

        return Scaffold(
          appBar: AppBar(
            title: Text(
              '${widget.game.whiteUsername} vs ${widget.game.blackUsername}',
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              TextButton.icon(
                onPressed: _openCollectSheet,
                icon: Icon(
                  isCollected
                      ? Icons.bookmark_added
                      : Icons.bookmark_add_outlined,
                  color: isCollected ? const Color(0xFF7FA650) : null,
                ),
                label: Text(
                  'Coleccionar',
                  style: TextStyle(
                    color: isCollected ? const Color(0xFF7FA650) : null,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _isAnalyzing
                    ? null
                    : () async {
                        await showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => AnalysisSettingsSheet(
                            initialConfig: widget.controller.analysisConfig,
                            onSave: (next) async {
                              await widget.controller.updateAnalysisConfig(
                                next,
                              );
                              if (mounted) {
                                setState(() {
                                  _analysis = widget.controller
                                      .getCachedAnalysis(widget.game);
                                });
                              }
                            },
                          ),
                        );
                      },
                icon: const Icon(Icons.tune),
                label: Text(
                  'Maia ${cfg.maiaElo} · ${cfg.coveragePercent.round()}%',
                ),
              ),
            ],
          ),
          body: isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 5,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: _buildBoardArea(),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: _buildSidePanel(),
                    ),
                  ],
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildBoardArea(),
                      const SizedBox(height: 12),
                      _buildSidePanelContent(),
                    ],
                  ),
                ),
        );
      },
    );
  }

  Widget _buildBoardArea() {
    final (lastFrom, lastTo) = _lastMoveSquares;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxSide = math.min(
          constraints.maxWidth,
          MediaQuery.of(context).size.height * 0.62,
        );
        final boardSize = maxSide.clamp(240.0, 560.0);

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: InteractiveChessBoard(
                size: boardSize,
                fen: _displayFen,
                orientation: widget.game.userSide,
                interactive: !_isEvaluatingReviewMove && !_isAnalyzing,
                lastMoveFrom: lastFrom,
                lastMoveTo: lastTo,
                arrows: _buildArrows(),
                onMoveUci: _onBoardMovePlayed,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Inicio',
                  onPressed: _currentPlyIndex > 0 || _isInVariation
                      ? () => _goToPly(0)
                      : null,
                  icon: const Icon(Icons.first_page),
                ),
                IconButton(
                  tooltip: 'Anterior',
                  onPressed: _currentPlyIndex > 0 || _variationCursor > 0
                      ? _stepBackward
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    _isViewingVariationMove
                        ? 'Jugada $_currentPlyIndex (+$_variationCursor) / ${_plies.length}'
                        : 'Jugada $_currentPlyIndex / ${_plies.length}',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
                IconButton(
                  tooltip: 'Siguiente',
                  onPressed: (!_reviewMode && _variationPlies.isNotEmpty)
                      ? (_variationCursor < _variationPlies.length
                            ? _stepForward
                            : null)
                      : (_currentPlyIndex < _plies.length ? _stepForward : null),
                  icon: const Icon(Icons.chevron_right),
                ),
                IconButton(
                  tooltip: 'Final',
                  onPressed: (!_reviewMode && _variationPlies.isNotEmpty)
                      ? (_variationCursor < _variationPlies.length
                            ? _stepToEnd
                            : null)
                      : (_currentPlyIndex < _plies.length ? _stepToEnd : null),
                  icon: const Icon(Icons.last_page),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildSidePanel() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, 16, 16, 16),
      child: _buildSidePanelContent(),
    );
  }

  Widget _buildSidePanelContent() {
    final analysis = _analysis;
    final cfg = widget.controller.analysisConfig;
    final activeCol = _activeCollection;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (activeCol != null && widget.collectionGameIndex != null) ...[
          _buildCollectionBanner(activeCol, widget.collectionGameIndex!),
          const SizedBox(height: 10),
        ],
        if (_reviewMode && analysis != null && analysis.userMistakes.isNotEmpty)
          _buildInteractiveReviewCard(analysis)
        else
          _buildLichessSummaryCard(analysis, cfg),
        const SizedBox(height: 12),
        if (_isAnalyzing) _buildProgressCard(),
        if (_analysisError != null)
          Card(
            color: Colors.red.withValues(alpha: 0.14),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Error en el análisis: $_analysisError',
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          ),
        if (!_reviewMode) ...[
          _buildStockfishAnalysisCard(cfg),
          const SizedBox(height: 12),
        ],
        if (analysis != null && !_reviewMode && !_isViewingVariationMove) ...[
          _buildSelectedPlyMaiaCard(analysis),
          const SizedBox(height: 12),
        ],
        _buildMoveListCard(analysis),
      ],
    );
  }

  Widget _buildLichessSummaryCard(
    GameAnalysisResult? analysis,
    AnalysisConfig cfg,
  ) {
    final isWhite = widget.game.userSide == ChessSide.white;
    final sideLabel = isWhite ? 'DEL BLANCO' : 'DEL NEGRO';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 14,
                  color: isWhite ? Colors.white : Colors.grey.shade700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isWhite
                        ? widget.game.whiteUsername
                        : widget.game.blackUsername,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Text(
                  'Maia ${cfg.maiaElo} · Top ${cfg.coveragePercent.round()}%',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF5CAEFF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (analysis == null) ...[
              const Text(
                'Analiza esta partida para detectar tus jugadas fuera del porcentaje de Maia cuando alguna jugada esperada por Maia la supere por más de 1 peón en Stockfish 19 (salvo si la jugada realizada supera +3.00).',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _isAnalyzing ? null : () => _runAnalysis(),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF1B78D0),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.play_arrow),
                label: Text('ANALIZAR CON MAIA ${cfg.maiaElo} + STOCKFISH 19'),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _StatRow(
                          count: analysis.userMistakes.length,
                          label: 'Errores a corregir',
                          color: analysis.userMistakes.isEmpty
                              ? Colors.white54
                              : const Color(0xFFE5534B),
                        ),
                        const SizedBox(height: 4),
                        _StatRow(
                          count: analysis.maiaAlignedCount,
                          label:
                              'Dentro del ${cfg.coveragePercent.round()}% Maia',
                          color: const Color(0xFF5CAEFF),
                        ),
                        const SizedBox(height: 4),
                        _StatRow(
                          count: analysis.averageCpLossVsMaia,
                          label: 'Pérdida prom. (cp)',
                          color: Colors.white70,
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${analysis.maiaAlignmentPercent.round()}% Maia',
                        style: const TextStyle(
                          fontSize: 15,
                          color: Color(0xFF7FA650),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (analysis.userMistakes.isNotEmpty)
                FilledButton.icon(
                  onPressed: _startReviewMistakes,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1B78D0),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    'REVISAR LOS ERRORES $sideLabel (${analysis.userMistakes.length})',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    '¡Sin errores según los criterios de Maia + Stockfish 19!',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.greenAccent),
                  ),
                ),
                if (_isInCollectionMode) ...[
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _completeCollectionGameAndAdvance,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF7FA650),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.arrow_forward),
                    label: Text(_collectionNextLabel()),
                  ),
                ],
              ],
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed:
                    _isAnalyzing ? null : () => _runAnalysis(forceRefresh: true),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Reanalizar con la configuración actual'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _collectionNextLabel() {
    final col = _activeCollection;
    final idx = widget.collectionGameIndex;
    if (col == null || idx == null) return 'Finalizar revisión';
    if (idx + 1 < col.games.length) {
      return 'Siguiente partida (${idx + 2}/${col.games.length})';
    }
    return 'Completar colección (Ciclo #${col.completedCycles + 1})';
  }

  Widget _buildCollectionBanner(GameCollection collection, int gameIndex) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1B78D0).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFF1B78D0).withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.collections_bookmark_outlined,
            size: 18,
            color: Color(0xFF5CAEFF),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${collection.name} · Partida ${gameIndex + 1} de ${collection.games.length}',
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFF7FA650).withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Ciclos: ${collection.completedCycles}',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: Color(0xFFA7D96C),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInteractiveReviewCard(GameAnalysisResult analysis) {
    final mistakes = analysis.userMistakes;
    final mistake = mistakes[_mistakeCursor];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.school_outlined, color: Color(0xFF5CAEFF)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Revisar error ${_mistakeCursor + 1} de ${mistakes.length} · Jugada ${mistake.moveNumber}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _goToPly(mistake.ply, exitReview: true),
                  child: const Text('Salir'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_reviewFeedback != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _reviewFeedbackPositive == true
                      ? Colors.green.withValues(alpha: 0.18)
                      : _reviewFeedbackPositive == false
                      ? Colors.red.withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _reviewFeedback!,
                  style: TextStyle(
                    color: _reviewFeedbackPositive == true
                        ? Colors.greenAccent
                        : _reviewFeedbackPositive == false
                        ? Colors.redAccent
                        : Colors.white,
                    height: 1.35,
                  ),
                ),
              ),
            if (_isEvaluatingReviewMove) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 10),
            Text(
              'Stockfish 19: tu jugada (${mistake.playedSan}) = ${mistake.playedStockfishScore?.displayLabel ?? "--"}',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
            if (_showSolutionArrows) ...[
              const SizedBox(height: 10),
              const Text(
                'Jugadas propuestas por Maia dentro del porcentaje:',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: mistake.maiaCandidatesInPercentage
                    .map(
                      (c) => Chip(
                        label: Text(
                          '${c.san} · ${(c.probability * 100).toStringAsFixed(0)}% (${c.stockfishScore?.displayLabel ?? "--"})',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                if (!_showSolutionArrows)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        setState(() => _showSolutionArrows = true);
                      },
                      child: const Text('Ver solución'),
                    ),
                  ),
                if (!_showSolutionArrows) const SizedBox(width: 8),
                if (_solvedCurrentMistake && _solvedPly != null) ...[
                  OutlinedButton.icon(
                    onPressed: () => _enterVariationFromSolvedMistake(),
                    icon: const Icon(Icons.alt_route, size: 17),
                    label: const Text('Explorar'),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      if (_mistakeCursor + 1 < mistakes.length) {
                        setState(() => _mistakeCursor += 1);
                        _loadCurrentMistake();
                        _syncCollectionProgress();
                      } else if (_isInCollectionMode) {
                        _completeCollectionGameAndAdvance();
                      } else {
                        _goToPly(mistake.ply, exitReview: true);
                      }
                    },
                    child: Text(
                      _mistakeCursor + 1 < mistakes.length
                          ? (_solvedCurrentMistake ? 'Siguiente error' : 'Saltar')
                          : (_isInCollectionMode
                                ? _collectionNextLabel()
                                : 'Finalizar revisión'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressCard() {
    final p = _progress;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    p?.phaseLabel ?? 'Inicializando Maia-3 y Stockfish 19...',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _cancelRequested = true),
                  child: const Text('Cancelar'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: p?.fraction),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectedPlyMaiaCard(GameAnalysisResult analysis) {
    if (_currentPlyIndex == 0) return const SizedBox.shrink();
    final analyzed = analysis.analyzedMoves
        .where((m) => m.ply == _currentPlyIndex)
        .firstOrNull;
    if (analyzed == null || analyzed.side != widget.game.userSide) {
      return const SizedBox.shrink();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Jugada ${analyzed.moveNumber}: ${analyzed.playedSan}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
                const Spacer(),
                Chip(
                  label: Text(
                    analyzed.isMistake
                        ? 'Error a corregir'
                        : analyzed.isWithinMaiaPercentage
                        ? 'Esperada por Maia'
                        : 'Válida (SF19)',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  backgroundColor: analyzed.isMistake
                      ? Colors.red.withValues(alpha: 0.22)
                      : Colors.green.withValues(alpha: 0.22),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Probabilidad Maia: ${(analyzed.playedProbability * 100).toStringAsFixed(1)}%'
              '${analyzed.playedStockfishScore != null ? " · SF19: ${analyzed.playedStockfishScore!.displayLabel}" : ""}',
              style: const TextStyle(fontSize: 12.5, color: Colors.white70),
            ),
            if (analyzed.maiaCandidatesInPercentage.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: analyzed.maiaCandidatesInPercentage
                    .map(
                      (c) => Chip(
                        label: Text(
                          '${c.san} ${(c.probability * 100).toStringAsFixed(0)}%'
                          '${c.stockfishScore != null ? " (${c.stockfishScore!.displayLabel})" : ""}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  StockfishScore _scoreFromWhitePerspective(
    StockfishScore score,
    ChessSide sideToMove,
  ) {
    return sideToMove == ChessSide.black
        ? StockfishUciHelper.invert(score)
        : score;
  }

  double _whiteEvalBarFraction(StockfishScore whiteScore) {
    if (whiteScore.mate != null) {
      return whiteScore.mate! > 0 ? 1.0 : 0.0;
    }
    final cp = (whiteScore.cp ?? 0).clamp(-1000, 1000);
    return 0.5 + 0.5 * (2.0 / (1.0 + math.exp(-0.004 * cp)) - 1.0);
  }

  List<({int index, String uci, String label})> _formatPvTokens(
    String fen,
    List<String> pvUci, {
    int maxMoves = 8,
  }) {
    final board = ch.Chess.fromFEN(fen);
    final tokens = <({int index, String uci, String label})>[];

    for (var i = 0; i < pvUci.length && i < maxMoves; i++) {
      final uci = pvUci[i];
      final move = ChessUciUtils.legalStandardMoves(board)[uci];
      if (move == null) break;
      final isWhiteTurn = board.turn == ch.Color.WHITE;
      final moveNum = board.move_number;
      final san = ChessUciUtils.sanForMove(board.fen, move);
      board.make_move(move);

      final prefix = isWhiteTurn
          ? '$moveNum. '
          : (i == 0 ? '$moveNum... ' : '');
      tokens.add((index: i, uci: uci, label: '$prefix$san'));
    }
    return tokens;
  }

  Widget _buildStockfishAnalysisCard(AnalysisConfig cfg) {
    final fen = _displayFen;
    final board = ch.Chess.fromFEN(fen);
    final sideToMove = ChessUciUtils.toSide(board.turn);
    final lines = _currentLiveLines;
    final topWhiteScore = (lines != null && lines.isNotEmpty)
        ? _scoreFromWhitePerspective(lines.first.score, sideToMove)
        : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.memory,
                  size: 18,
                  color: _stockfishAnalysisEnabled
                      ? const Color(0xFF7FA650)
                      : Colors.white54,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Stockfish 19 · Depth ${cfg.stockfishDepth}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (topWhiteScore != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: topWhiteScore.comparableValue >= 0
                          ? Colors.white
                          : const Color(0xFF2B2925),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(
                      topWhiteScore.displayLabel,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: topWhiteScore.comparableValue >= 0
                            ? Colors.black
                            : Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Switch(
                  value: _stockfishAnalysisEnabled,
                  onChanged: _isAnalyzing
                      ? null
                      : (enabled) {
                          setState(() => _stockfishAnalysisEnabled = enabled);
                          if (enabled) {
                            _triggerLiveStockfishAnalysis(immediate: true);
                          } else {
                            _liveStockfishDebounce?.cancel();
                            setState(() => _isEvaluatingPosition = false);
                          }
                        },
                ),
              ],
            ),
            if (!_stockfishAnalysisEnabled)
              const Text(
                'Mueve piezas en el tablero o activa Stockfish para explorar secuencias de jugadas que no se jugaron en la partida.',
                style: TextStyle(fontSize: 12.5, color: Colors.white70),
              )
            else ...[
              if (topWhiteScore != null) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    height: 8,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final whiteFraction = _whiteEvalBarFraction(
                          topWhiteScore,
                        );
                        return Stack(
                          children: [
                            Container(color: const Color(0xFF1F1D1A)),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              width: constraints.maxWidth * whiteFraction,
                              color: Colors.white,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
              if (_isEvaluatingPosition) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              if (_liveStockfishError != null) ...[
                const SizedBox(height: 8),
                Text(
                  'No se pudo analizar la posición: $_liveStockfishError',
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ] else if (lines != null && lines.isEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  board.in_checkmate
                      ? 'Jaque mate.'
                      : board.game_over
                      ? 'Posición final (tablas).'
                      : 'Sin variantes disponibles.',
                  style: const TextStyle(fontSize: 12.5, color: Colors.white70),
                ),
              ] else if (lines != null) ...[
                const SizedBox(height: 8),
                for (final line in lines) ...[
                  Builder(
                    builder: (context) {
                      final whiteScore = _scoreFromWhitePerspective(
                        line.score,
                        sideToMove,
                      );
                      final tokens = _formatPvTokens(fen, line.pvUci);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 54,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: whiteScore.comparableValue >= 0
                                    ? Colors.white.withValues(alpha: 0.9)
                                    : const Color(0xFF2B2925),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Text(
                                whiteScore.displayLabel,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: whiteScore.comparableValue >= 0
                                      ? Colors.black
                                      : Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: tokens
                                    .map(
                                      (tok) => InkWell(
                                        onTap: () => _playPvMoves(
                                          line.pvUci,
                                          tok.index + 1,
                                        ),
                                        borderRadius: BorderRadius.circular(4),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(
                                              alpha: 0.06,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Text(
                                            tok.label,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMoveListCard(GameAnalysisResult? analysis) {
    final mistakesByPly = <int, AnalyzedMove>{
      if (analysis != null)
        for (final m in analysis.userMistakes) m.ply: m,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_isInVariation) ...[
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B78D0).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: const Color(0xFF1B78D0).withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.alt_route,
                          size: 16,
                          color: Color(0xFF5CAEFF),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Variante desde jugada $_currentPlyIndex',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                              color: Color(0xFF5CAEFF),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _clearVariation,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 28),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('Volver a partida'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (var i = 0; i < _variationPlies.length; i++)
                          Builder(
                            builder: (context) {
                              final p = _variationPlies[i];
                              final selected = _variationCursor == i + 1;
                              final prefix = p.side == ChessSide.white
                                  ? '${p.moveNumber}. '
                                  : (i == 0 ? '${p.moveNumber}... ' : '');
                              return InkWell(
                                onTap: () => _selectVariationIndex(i + 1),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? const Color(0xFF7FA650)
                                        : Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '$prefix${p.san}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: selected
                                          ? FontWeight.bold
                                          : null,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const Text(
              'Movimientos',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: _plies.map((p) {
                final selected =
                    !_isViewingVariationMove && _currentPlyIndex == p.ply;
                final isMistake = mistakesByPly.containsKey(p.ply);
                final prefix = p.side == ChessSide.white
                    ? '${p.moveNumber}. '
                    : '';
                return InkWell(
                  onTap: () => _goToPly(p.ply),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? const Color(0xFF1B78D0)
                          : isMistake
                          ? Colors.red.withValues(alpha: 0.25)
                          : Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '$prefix${p.san}${isMistake ? "?" : ""}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            selected || isMistake ? FontWeight.bold : null,
                        color: isMistake && !selected
                            ? Colors.redAccent
                            : Colors.white,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.count,
    required this.label,
    required this.color,
  });

  final int count;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 28,
          child: Text(
            '$count',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 15,
              color: color,
            ),
          ),
        ),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13.5, color: color),
          ),
        ),
      ],
    );
  }
}
