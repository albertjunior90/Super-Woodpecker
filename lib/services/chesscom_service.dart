import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/chess_game.dart';

/// Fetches player profile and public game archives from Chess.com Published-Data API.
class ChessComService {
  ChessComService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _headers = {
    'Accept': 'application/json',
  };

  /// Verifies that the Chess.com username exists and returns a connected account.
  Future<ConnectedAccount> connectUsername(String username) async {
    final clean = username.trim().toLowerCase();
    if (clean.isEmpty) {
      throw const ChessComApiException('Ingresa un usuario de Chess.com.');
    }

    final res = await _client.get(
      Uri.https('api.chess.com', '/pub/player/${Uri.encodeComponent(clean)}'),
      headers: _headers,
    );

    if (res.statusCode == 404) {
      throw ChessComApiException(
        'Usuario "$username" no encontrado en Chess.com.',
      );
    }
    if (res.statusCode != 200) {
      throw ChessComApiException(
        'Error al verificar usuario de Chess.com (HTTP ${res.statusCode}).',
      );
    }

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final canonical = data['username'] as String? ?? clean;

    return ConnectedAccount(
      platform: GamePlatform.chessCom,
      username: canonical,
    );
  }

  /// Fetches up to [maxGames] recent standard games across recent monthly archives.
  Future<List<ChessGameSummary>> fetchGames(
    ConnectedAccount account, {
    int maxArchives = 4,
    int maxGames = 100,
  }) async {
    final clean = account.username.trim().toLowerCase();
    final archivesRes = await _client.get(
      Uri.https('api.chess.com', '/pub/player/${Uri.encodeComponent(clean)}/games/archives'),
      headers: _headers,
    );

    if (archivesRes.statusCode != 200) {
      throw ChessComApiException(
        'Error al consultar archivos de Chess.com (HTTP ${archivesRes.statusCode}).',
      );
    }

    final archivesJson = jsonDecode(archivesRes.body) as Map<String, dynamic>;
    final archiveUrls =
        (archivesJson['archives'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();

    final games = <ChessGameSummary>[];
    for (var i = archiveUrls.length - 1; i >= 0 && games.length < maxGames; i--) {
      if (archiveUrls.length - 1 - i >= maxArchives) break;

      final monthRes = await _client.get(
        Uri.parse(archiveUrls[i]),
        headers: _headers,
      );
      if (monthRes.statusCode != 200) continue;

      final monthData = jsonDecode(monthRes.body) as Map<String, dynamic>;
      final monthGames = monthData['games'] as List<dynamic>? ?? const [];

      for (var j = monthGames.length - 1; j >= 0 && games.length < maxGames; j--) {
        final raw = monthGames[j] as Map<String, dynamic>;
        final parsed = parseChessComGameJson(raw, account.username);
        if (parsed != null) games.add(parsed);
      }
    }

    return games;
  }

  static ChessGameSummary? parseChessComGameJson(
    Map<String, dynamic> json,
    String authenticatedUsername,
  ) {
    final rules = json['rules'] as String? ?? 'chess';
    if (rules != 'chess') return null;

    final pgn = json['pgn'] as String?;
    final url = json['url'] as String? ?? '';
    if (pgn == null || pgn.isEmpty) return null;

    final white = json['white'] as Map<String, dynamic>? ?? const {};
    final black = json['black'] as Map<String, dynamic>? ?? const {};
    final whiteUser = white['username'] as String? ?? 'Unknown';
    final blackUser = black['username'] as String? ?? 'Unknown';

    final userLower = authenticatedUsername.toLowerCase();
    final userSide =
        blackUser.toLowerCase() == userLower ? ChessSide.black : ChessSide.white;

    final whiteResult = white['result'] as String? ?? '';
    final blackResult = black['result'] as String? ?? '';
    final String result;
    if (whiteResult == 'win') {
      result = '1-0';
    } else if (blackResult == 'win') {
      result = '0-1';
    } else if (_isDrawResult(whiteResult) || _isDrawResult(blackResult)) {
      result = '1/2-1/2';
    } else {
      result = '*';
    }

    final endTimeSec = (json['end_time'] as num?)?.toInt() ?? 0;
    final playedAt = DateTime.fromMillisecondsSinceEpoch(endTimeSec * 1000);

    final timeClass = json['time_class'] as String? ?? 'blitz';
    final category = _mapTimeClass(timeClass);

    final tcRaw = json['time_control'] as String? ?? timeClass;
    final timeLabel = _formatTimeControl(tcRaw);

    final id = (json['uuid'] as String?) ??
        (url.isNotEmpty ? url.split('/').last : '${playedAt.millisecondsSinceEpoch}');

    String? openingName;
    final ecoUrl = json['eco'] as String?;
    if (ecoUrl != null && ecoUrl.contains('/openings/')) {
      openingName = ecoUrl.split('/openings/').last.replaceAll('-', ' ');
    }

    return ChessGameSummary(
      id: id,
      platform: GamePlatform.chessCom,
      url: url,
      whiteUsername: whiteUser,
      blackUsername: blackUser,
      whiteElo: (white['rating'] as num?)?.toInt(),
      blackElo: (black['rating'] as num?)?.toInt(),
      userSide: userSide,
      result: result,
      playedAt: playedAt,
      timeControlLabel: timeLabel,
      timeControlCategory: category,
      pgn: pgn,
      openingName: openingName,
      termination: userSide == ChessSide.white ? whiteResult : blackResult,
    );
  }

  static bool _isDrawResult(String value) {
    return const {
      'agreed',
      'repetition',
      'stalemate',
      'insufficient',
      '50move',
      'timevsinsufficient',
    }.contains(value);
  }

  static TimeControlCategory _mapTimeClass(String timeClass) {
    return switch (timeClass) {
      'bullet' => TimeControlCategory.bullet,
      'blitz' => TimeControlCategory.blitz,
      'rapid' => TimeControlCategory.rapid,
      _ => TimeControlCategory.classical,
    };
  }

  static String _formatTimeControl(String raw) {
    if (raw.contains('/')) {
      final parts = raw.split('/');
      if (parts.length == 2) {
        final days = (int.tryParse(parts[1]) ?? 86400) ~/ 86400;
        return '${days}d';
      }
      return raw;
    }
    final parts = raw.split('+');
    final baseSec = int.tryParse(parts[0]);
    if (baseSec == null) return raw;
    final inc = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    if (baseSec < 60) {
      return '${baseSec}s+$inc';
    }
    return '${baseSec ~/ 60}+$inc';
  }
}

class ChessComApiException implements Exception {
  const ChessComApiException(this.message);
  final String message;

  @override
  String toString() => message;
}
