import 'dart:typed_data';

import 'package:chess/chess.dart' as ch;

import '../models/chess_game.dart';

/// Parsed mainline ply from a PGN game.
class ParsedGamePly {
  const ParsedGamePly({
    required this.ply,
    required this.moveNumber,
    required this.side,
    required this.uci,
    required this.san,
    required this.fromSquare,
    required this.toSquare,
    required this.fenBefore,
    required this.fenAfter,
    required this.inCheckAfter,
    this.promotion,
  });

  final int ply;
  final int moveNumber;
  final ChessSide side;
  final String uci;
  final String san;
  final String fromSquare;
  final String toSquare;
  final String? promotion;
  final String fenBefore;
  final String fenAfter;
  final bool inCheckAfter;
}

class ParsedPgnResult {
  const ParsedPgnResult({
    required this.initialFen,
    required this.plies,
  });

  final String initialFen;
  final List<ParsedGamePly> plies;
}

/// Utilities for converting between `package:chess` moves/FENs and Maia-3 / UCI.
class ChessUciUtils {
  static const List<String> _pieceOrder = [
    'P', 'N', 'B', 'R', 'Q', 'K',
    'p', 'n', 'b', 'r', 'q', 'k',
  ];

  static final _fenHeaderRegex = RegExp(r'\[FEN\s+"([^"]+)"\]');
  static final _nagRegex = RegExp(r'\s*\$\d+');

  static ChessSide toSide(ch.Color color) =>
      color == ch.Color.WHITE ? ChessSide.white : ChessSide.black;

  /// Converts a `package:chess` [ch.Move] to standard 4/5-char UCI (e.g. `e1g1`, `e7e8q`).
  static String moveToUci(ch.Move move) {
    final promo = move.promotion?.name ?? '';
    return '${move.fromAlgebraic}${move.toAlgebraic}$promo';
  }

  /// Returns all legal moves for [chess] mapped by standard UCI -> [ch.Move].
  static Map<String, ch.Move> legalStandardMoves(ch.Chess chess) {
    final result = <String, ch.Move>{};
    for (final move in chess.generate_moves()) {
      result[moveToUci(move)] = move;
    }
    return result;
  }

  /// Computes SAN for [move] at [fen] without mutating any caller board.
  static String sanForMove(String fen, ch.Move move) {
    final copy = ch.Chess.fromFEN(fen);
    return copy.move_to_san(move);
  }

  /// Parses [pgn] into an initial FEN and list of mainline [ParsedGamePly].
  static ParsedPgnResult parsePgn(String pgn) {
    final cleaned = pgn.replaceAll(_nagRegex, '');
    final loader = ch.Chess();
    loader.load_pgn(cleaned);

    final fenMatch = _fenHeaderRegex.firstMatch(cleaned);
    final initialFen =
        fenMatch != null ? fenMatch.group(1)! : ch.Chess.DEFAULT_POSITION;

    final replay = ch.Chess.fromFEN(initialFen);
    final plies = <ParsedGamePly>[];

    for (var i = 0; i < loader.history.length; i++) {
      final histMove = loader.history[i].move;
      final fenBefore = replay.fen;
      final side = toSide(replay.turn);
      final moveNumber = replay.move_number;
      final uci = moveToUci(histMove);
      final san = replay.move_to_san(histMove);
      replay.make_move(histMove);
      final fenAfter = replay.fen;

      plies.add(
        ParsedGamePly(
          ply: i + 1,
          moveNumber: moveNumber,
          side: side,
          uci: uci,
          san: san,
          fromSquare: histMove.fromAlgebraic,
          toSquare: histMove.toAlgebraic,
          promotion: histMove.promotion?.name,
          fenBefore: fenBefore,
          fenAfter: fenAfter,
          inCheckAfter: replay.in_check,
        ),
      );
    }

    return ParsedPgnResult(initialFen: initialFen, plies: plies);
  }

  /// Mirrors a square vertically (rank 1 <-> 8), keeping file unchanged.
  static String mirrorSquare(String square) {
    final file = square[0];
    final rank = 9 - int.parse(square[1]);
    return '$file$rank';
  }

  /// Mirrors a UCI move vertically (for converting Black-to-move Maia-3 outputs).
  static String mirrorMove(String uci) {
    final from = mirrorSquare(uci.substring(0, 2));
    final to = mirrorSquare(uci.substring(2, 4));
    final promo = uci.length > 4 ? uci.substring(4) : '';
    return '$from$to$promo';
  }

  /// Mirrors a FEN vertically and swaps piece colors/turn/castling rights so Black becomes White.
  static String mirrorFen(String fen) {
    final parts = fen.split(' ');
    final ranks = parts[0].split('/');
    final mirroredRanks = ranks.reversed.map(_swapCaseInRank).join('/');
    final active = parts[1] == 'w' ? 'b' : 'w';
    final castling = _swapCastlingRights(parts[2]);
    final ep = parts[3] != '-' ? mirrorSquare(parts[3]) : '-';
    final half = parts.length > 4 ? parts[4] : '0';
    final full = parts.length > 5 ? parts[5] : '1';
    return '$mirroredRanks $active $castling $ep $half $full';
  }

  static String _swapCaseInRank(String rank) {
    final buf = StringBuffer();
    for (var i = 0; i < rank.length; i++) {
      final chStr = rank[i];
      final code = chStr.codeUnitAt(0);
      if (code >= 65 && code <= 90) {
        buf.write(chStr.toLowerCase());
      } else if (code >= 97 && code <= 122) {
        buf.write(chStr.toUpperCase());
      } else {
        buf.write(chStr);
      }
    }
    return buf.toString();
  }

  static String _swapCastlingRights(String castling) {
    if (castling == '-') return '-';
    final hasK = castling.contains('k');
    final hasQ = castling.contains('q');
    final hask = castling.contains('K');
    final hasq = castling.contains('Q');
    final buf = StringBuffer();
    if (hasK) buf.write('K');
    if (hasQ) buf.write('Q');
    if (hask) buf.write('k');
    if (hasq) buf.write('q');
    return buf.isEmpty ? '-' : buf.toString();
  }

  /// Encodes a FEN (already oriented so White is to move) into Maia-3 (64 * 12) Float32 tokens.
  static Float32List boardToMaia3Tokens(String whiteOrientedFen) {
    final tensor = Float32List(64 * 12);
    final placement = whiteOrientedFen.split(' ')[0];
    final rows = placement.split('/');
    for (var rank = 0; rank < 8; rank++) {
      final row = 7 - rank;
      var file = 0;
      for (final rune in rows[rank].runes) {
        final chStr = String.fromCharCode(rune);
        final digit = int.tryParse(chStr);
        if (digit != null) {
          file += digit;
        } else {
          final pieceIdx = _pieceOrder.indexOf(chStr);
          if (pieceIdx >= 0) {
            final square = row * 8 + file;
            tensor[square * 12 + pieceIdx] = 1.0;
          }
          file += 1;
        }
      }
    }
    return tensor;
  }
}
