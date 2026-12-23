import 'dart:math' as math;

import 'package:chess/chess.dart' as ch;
import 'package:flutter/material.dart';

import '../engines/chess_uci_utils.dart';
import '../models/chess_game.dart';

/// Arrow overlay drawn on [InteractiveChessBoard].
class BoardArrow {
  const BoardArrow({
    required this.from,
    required this.to,
    required this.color,
    this.scale = 1.0,
  });

  final String from;
  final String to;
  final Color color;
  final double scale;
}

/// Pure Flutter Lichess-style interactive chessboard compatible with Android, iOS, and Web.
class InteractiveChessBoard extends StatefulWidget {
  const InteractiveChessBoard({
    super.key,
    required this.size,
    required this.fen,
    required this.orientation,
    this.interactive = false,
    this.lastMoveFrom,
    this.lastMoveTo,
    this.arrows = const [],
    this.onMoveUci,
  });

  final double size;
  final String fen;
  final ChessSide orientation;
  final bool interactive;
  final String? lastMoveFrom;
  final String? lastMoveTo;
  final List<BoardArrow> arrows;
  final void Function(String uci)? onMoveUci;

  @override
  State<InteractiveChessBoard> createState() => _InteractiveChessBoardState();
}

class _InteractiveChessBoardState extends State<InteractiveChessBoard> {
  String? _selectedSquare;
  late ch.Chess _board;
  late Map<String, ch.Move> _legalByUci;

  @override
  void initState() {
    super.initState();
    _syncBoard();
  }

  @override
  void didUpdateWidget(covariant InteractiveChessBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fen != widget.fen ||
        oldWidget.interactive != widget.interactive) {
      _selectedSquare = null;
      _syncBoard();
    }
  }

  void _syncBoard() {
    _board = ch.Chess.fromFEN(widget.fen);
    _legalByUci = widget.interactive
        ? ChessUciUtils.legalStandardMoves(_board)
        : const {};
  }

  String _squareAt(int visualRow, int visualCol) {
    final fileIdx =
        widget.orientation == ChessSide.white ? visualCol : 7 - visualCol;
    final rankNum =
        widget.orientation == ChessSide.white ? 8 - visualRow : visualRow + 1;
    const files = 'abcdefgh';
    return '${files[fileIdx]}$rankNum';
  }

  Set<String> _destinationsFrom(String from) {
    if (!widget.interactive) return const {};
    final dests = <String>{};
    for (final move in _legalByUci.values) {
      if (move.fromAlgebraic == from) {
        dests.add(move.toAlgebraic);
      }
    }
    return dests;
  }

  Future<void> _attemptMove(String from, String to) async {
    final matching = _legalByUci.entries
        .where((e) => e.value.fromAlgebraic == from && e.value.toAlgebraic == to)
        .toList();
    if (matching.isEmpty) return;

    setState(() => _selectedSquare = null);

    if (matching.length == 1) {
      widget.onMoveUci?.call(matching.first.key);
      return;
    }

    // Promotion choice dialog
    final turnSide = _board.turn == ch.Color.WHITE ? 'w' : 'b';
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Elige promoción'),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: ['q', 'r', 'b', 'n'].map((promo) {
            return InkWell(
              onTap: () => Navigator.of(ctx).pop('$from$to$promo'),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Image.asset(
                  'assets/pieces/$turnSide${promo.toUpperCase()}.webp',
                  width: 44,
                  height: 44,
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
    if (chosen != null) {
      widget.onMoveUci?.call(chosen);
    }
  }

  void _onTapSquare(String sq, ch.Piece? piece) {
    if (!widget.interactive) return;

    final selected = _selectedSquare;
    if (selected != null) {
      final dests = _destinationsFrom(selected);
      if (dests.contains(sq)) {
        _attemptMove(selected, sq);
        return;
      }
      if (selected == sq) {
        setState(() => _selectedSquare = null);
        return;
      }
    }

    if (piece != null && piece.color == _board.turn) {
      setState(() => _selectedSquare = sq);
    } else {
      setState(() => _selectedSquare = null);
    }
  }

  String _assetForPiece(ch.Piece piece) {
    final side = piece.color == ch.Color.WHITE ? 'w' : 'b';
    final letter = piece.type.name.toUpperCase();
    return 'assets/pieces/$side$letter.webp';
  }

  @override
  Widget build(BuildContext context) {
    final squareSize = widget.size / 8;
    final dests = _selectedSquare != null
        ? _destinationsFrom(_selectedSquare!)
        : const <String>{};
    final inCheck = _board.in_check;
    final checkKingSquare = inCheck
        ? ch.Chess.algebraic(_board.kings[_board.turn])
        : null;

    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        children: [
          Column(
            children: List.generate(8, (row) {
              return Row(
                children: List.generate(8, (col) {
                  final sq = _squareAt(row, col);
                  final isLight = (row + col) % 2 == 0;
                  final piece = _board.get(sq);
                  final isLastMove =
                      sq == widget.lastMoveFrom || sq == widget.lastMoveTo;
                  final isSelected = sq == _selectedSquare;
                  final isTarget = dests.contains(sq);
                  final isCheckSquare = sq == checkKingSquare;

                  Color bg = isLight
                      ? const Color(0xFFF0D9B5)
                      : const Color(0xFFB58863);
                  if (isSelected) {
                    bg = isLight
                        ? const Color(0xFFBACB44)
                        : const Color(0xFF9FB034);
                  } else if (isLastMove) {
                    bg = isLight
                        ? const Color(0xFFCDD26A)
                        : const Color(0xFFAAA23A);
                  }

                  final canDrag = widget.interactive &&
                      piece != null &&
                      piece.color == _board.turn;

                  Widget pieceWidget = piece == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: EdgeInsets.all(squareSize * 0.06),
                          child: Image.asset(
                            _assetForPiece(piece),
                            fit: BoxFit.contain,
                          ),
                        );

                  if (canDrag) {
                    pieceWidget = Draggable<String>(
                      data: sq,
                      feedback: SizedBox.square(
                        dimension: squareSize * 1.15,
                        child: Image.asset(_assetForPiece(piece)),
                      ),
                      childWhenDragging: const SizedBox.shrink(),
                      onDragStarted: () {
                        setState(() => _selectedSquare = sq);
                      },
                      child: pieceWidget,
                    );
                  }

                  final coordColor = isLight
                      ? const Color(0xFF8C6239)
                      : const Color(0xFFF0D9B5);

                  return DragTarget<String>(
                    onWillAcceptWithDetails: (details) =>
                        _destinationsFrom(details.data).contains(sq),
                    onAcceptWithDetails: (details) =>
                        _attemptMove(details.data, sq),
                    builder: (context, candidateData, rejectedData) {
                      return GestureDetector(
                        onTap: () => _onTapSquare(sq, piece),
                        child: Container(
                          width: squareSize,
                          height: squareSize,
                          decoration: BoxDecoration(
                            color: bg,
                            gradient: isCheckSquare
                                ? const RadialGradient(
                                    colors: [
                                      Color(0xFFFF2222),
                                      Color(0x88CC0000),
                                      Colors.transparent,
                                    ],
                                    stops: [0.0, 0.55, 1.0],
                                  )
                                : null,
                          ),
                          child: Stack(
                            children: [
                              if (col == 0)
                                Positioned(
                                  top: 2,
                                  left: 3,
                                  child: Text(
                                    sq[1],
                                    style: TextStyle(
                                      fontSize: squareSize * 0.2,
                                      fontWeight: FontWeight.bold,
                                      color: coordColor,
                                    ),
                                  ),
                                ),
                              if (row == 7)
                                Positioned(
                                  bottom: 1,
                                  right: 3,
                                  child: Text(
                                    sq[0],
                                    style: TextStyle(
                                      fontSize: squareSize * 0.2,
                                      fontWeight: FontWeight.bold,
                                      color: coordColor,
                                    ),
                                  ),
                                ),
                              Positioned.fill(child: pieceWidget),
                              if (isTarget)
                                Center(
                                  child: Container(
                                    width: piece == null
                                        ? squareSize * 0.30
                                        : squareSize * 0.86,
                                    height: piece == null
                                        ? squareSize * 0.30
                                        : squareSize * 0.86,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: piece == null
                                          ? Colors.black.withValues(alpha: 0.22)
                                          : Colors.transparent,
                                      border: piece != null
                                          ? Border.all(
                                              color: Colors.black
                                                  .withValues(alpha: 0.28),
                                              width: squareSize * 0.09,
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                }),
              );
            }),
          ),
          if (widget.arrows.isNotEmpty)
            IgnorePointer(
              child: CustomPaint(
                size: Size.square(widget.size),
                painter: _ArrowsPainter(
                  arrows: widget.arrows,
                  orientation: widget.orientation,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ArrowsPainter extends CustomPainter {
  const _ArrowsPainter({
    required this.arrows,
    required this.orientation,
  });

  final List<BoardArrow> arrows;
  final ChessSide orientation;

  Offset _centerOf(String sq, double squareSize) {
    final fileIdx = sq.codeUnitAt(0) - 'a'.codeUnitAt(0);
    final rankIdx = int.parse(sq[1]) - 1;
    final col = orientation == ChessSide.white ? fileIdx : 7 - fileIdx;
    final row = orientation == ChessSide.white ? 7 - rankIdx : rankIdx;
    return Offset((col + 0.5) * squareSize, (row + 0.5) * squareSize);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final squareSize = size.width / 8;
    for (final arrow in arrows) {
      if (arrow.from == arrow.to) continue;
      final start = _centerOf(arrow.from, squareSize);
      final end = _centerOf(arrow.to, squareSize);
      final angle = math.atan2(end.dy - start.dy, end.dx - start.dx);
      final headLen = squareSize * 0.36 * arrow.scale;
      final lineEnd = Offset(
        end.dx - headLen * 0.65 * math.cos(angle),
        end.dy - headLen * 0.65 * math.sin(angle),
      );
      final lineStart = Offset(
        start.dx + squareSize * 0.18 * math.cos(angle),
        start.dy + squareSize * 0.18 * math.sin(angle),
      );

      final linePaint = Paint()
        ..color = arrow.color
        ..strokeWidth = squareSize * 0.17 * arrow.scale
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(lineStart, lineEnd, linePaint);

      const headAngle = math.pi / 5.5;
      final path = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(
          end.dx - headLen * math.cos(angle - headAngle),
          end.dy - headLen * math.sin(angle - headAngle),
        )
        ..lineTo(
          end.dx - headLen * math.cos(angle + headAngle),
          end.dy - headLen * math.sin(angle + headAngle),
        )
        ..close();

      canvas.drawPath(
        path,
        Paint()
          ..color = arrow.color
          ..style = PaintingStyle.fill,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ArrowsPainter oldDelegate) {
    return oldDelegate.arrows != arrows ||
        oldDelegate.orientation != orientation;
  }
}
