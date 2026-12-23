import 'package:super_woodpecker/models/chess_game.dart';
import 'package:super_woodpecker/services/chesscom_service.dart';
import 'package:super_woodpecker/services/game_repository.dart';
import 'package:super_woodpecker/services/lichess_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Lichess & Chess.com parsing, chronological sort and filtering', () {
    test('parses Lichess NDJSON game and maps time control categories', () {
      final rapid = LichessService.parseLichessGameJson({
        'id': 'abc123',
        'variant': 'standard',
        'speed': 'rapid',
        'createdAt': 1700000100000,
        'winner': 'white',
        'status': 'mate',
        'clock': {'initial': 600, 'increment': 0},
        'players': {
          'white': {
            'user': {'name': 'MyUser'},
            'rating': 1520,
          },
          'black': {
            'user': {'name': 'Opponent'},
            'rating': 1510,
          },
        },
        'pgn': '1. e4 e5 2. Nf3 Nc6 *',
      }, 'myuser');

      expect(rapid, isNotNull);
      expect(rapid!.platform, GamePlatform.lichess);
      expect(rapid.timeControlCategory, TimeControlCategory.rapid);
      expect(rapid.timeControlLabel, '10+0');
      expect(rapid.userSide, ChessSide.white);
      expect(rapid.userOutcome, 'W');
    });

    test('parses Chess.com JSON game and maps time control categories', () {
      final blitz = ChessComService.parseChessComGameJson({
        'url': 'https://www.chess.com/game/live/999',
        'uuid': 'cc-999',
        'rules': 'chess',
        'time_class': 'blitz',
        'time_control': '180+2',
        'end_time': 1700000200,
        'white': {'username': 'Other', 'rating': 1600, 'result': 'win'},
        'black': {'username': 'MyUser', 'rating': 1580, 'result': 'checkmated'},
        'pgn': '1. d4 d5 2. c4 e6 *',
      }, 'myuser');

      expect(blitz, isNotNull);
      expect(blitz!.platform, GamePlatform.chessCom);
      expect(blitz.timeControlCategory, TimeControlCategory.blitz);
      expect(blitz.timeControlLabel, '3+2');
      expect(blitz.userSide, ChessSide.black);
      expect(blitz.userOutcome, 'L');
    });

    test('merges, sorts chronologically, and filters by bullet/blitz/rapid/classical', () {
      final g1 = ChessGameSummary(
        id: '1',
        platform: GamePlatform.lichess,
        url: '',
        whiteUsername: 'a',
        blackUsername: 'b',
        whiteElo: 1200,
        blackElo: 1200,
        userSide: ChessSide.white,
        result: '1-0',
        playedAt: DateTime(2026, 1, 1, 10),
        timeControlLabel: '1+0',
        timeControlCategory: TimeControlCategory.bullet,
        pgn: '1. e4 e5 *',
      );
      final g2 = ChessGameSummary(
        id: '2',
        platform: GamePlatform.chessCom,
        url: '',
        whiteUsername: 'a',
        blackUsername: 'b',
        whiteElo: 1200,
        blackElo: 1200,
        userSide: ChessSide.white,
        result: '1-0',
        playedAt: DateTime(2026, 1, 2, 10),
        timeControlLabel: '30+0',
        timeControlCategory: TimeControlCategory.classical,
        pgn: '1. d4 d5 *',
      );
      final g3 = ChessGameSummary(
        id: '3',
        platform: GamePlatform.lichess,
        url: '',
        whiteUsername: 'a',
        blackUsername: 'b',
        whiteElo: 1200,
        blackElo: 1200,
        userSide: ChessSide.white,
        result: '1-0',
        playedAt: DateTime(2026, 1, 3, 10),
        timeControlLabel: '10+0',
        timeControlCategory: TimeControlCategory.rapid,
        pgn: '1. c4 e5 *',
      );

      final allDesc = GameRepository.filterAndSort([g1, g2, g3]);
      expect(allDesc.map((g) => g.id).toList(), ['3', '2', '1']);

      final allAsc = GameRepository.filterAndSort(
        [g1, g2, g3],
        newestFirst: false,
      );
      expect(allAsc.map((g) => g.id).toList(), ['1', '2', '3']);

      final rapidAndBullet = GameRepository.filterAndSort(
        [g1, g2, g3],
        categories: {TimeControlCategory.rapid, TimeControlCategory.bullet},
      );
      expect(rapidAndBullet.map((g) => g.id).toList(), ['3', '1']);

      final classicalOnly = GameRepository.filterAndSort(
        [g1, g2, g3],
        categories: {TimeControlCategory.classical},
      );
      expect(classicalOnly.map((g) => g.id).toList(), ['2']);
    });
  });
}
