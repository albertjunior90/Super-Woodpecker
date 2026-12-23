/// Side of the board (White or Black).
enum ChessSide {
  white,
  black;

  ChessSide get opposite =>
      this == ChessSide.white ? ChessSide.black : ChessSide.white;

  String get labelEs => this == ChessSide.white ? 'Blancas' : 'Negras';
}

/// Source platform of a chess game.
enum GamePlatform {
  lichess,
  chessCom;

  String get label => switch (this) {
    GamePlatform.lichess => 'Lichess',
    GamePlatform.chessCom => 'Chess.com',
  };
}

/// Time control bucket requested by the user.
enum TimeControlCategory {
  bullet,
  blitz,
  rapid,
  classical;

  String get label => switch (this) {
    TimeControlCategory.bullet => 'Bullet',
    TimeControlCategory.blitz => 'Blitz',
    TimeControlCategory.rapid => 'Rápida',
    TimeControlCategory.classical => 'Clásica',
  };
}

/// Unified representation of a game fetched from Lichess or Chess.com.
class ChessGameSummary {
  const ChessGameSummary({
    required this.id,
    required this.platform,
    required this.url,
    required this.whiteUsername,
    required this.blackUsername,
    required this.whiteElo,
    required this.blackElo,
    required this.userSide,
    required this.result,
    required this.playedAt,
    required this.timeControlLabel,
    required this.timeControlCategory,
    required this.pgn,
    this.openingName,
    this.termination,
  });

  final String id;
  final GamePlatform platform;
  final String url;
  final String whiteUsername;
  final String blackUsername;
  final int? whiteElo;
  final int? blackElo;
  final ChessSide userSide;
  final String result; // '1-0', '0-1', '1/2-1/2', '*'
  final DateTime playedAt;
  final String timeControlLabel;
  final TimeControlCategory timeControlCategory;
  final String pgn;
  final String? openingName;
  final String? termination;

  String get uniqueKey => '${platform.name}:$id';

  String get opponentUsername =>
      userSide == ChessSide.white ? blackUsername : whiteUsername;

  int? get userElo => userSide == ChessSide.white ? whiteElo : blackElo;

  int? get opponentElo => userSide == ChessSide.white ? blackElo : whiteElo;

  /// Outcome from the authenticated user's perspective: 'W', 'L', 'D', or '*'.
  String get userOutcome {
    if (result == '1/2-1/2') return 'D';
    if (result == '1-0') return userSide == ChessSide.white ? 'W' : 'L';
    if (result == '0-1') return userSide == ChessSide.black ? 'W' : 'L';
    return '*';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'platform': platform.name,
    'url': url,
    'whiteUsername': whiteUsername,
    'blackUsername': blackUsername,
    'whiteElo': whiteElo,
    'blackElo': blackElo,
    'userSide': userSide.name,
    'result': result,
    'playedAt': playedAt.toUtc().toIso8601String(),
    'timeControlLabel': timeControlLabel,
    'timeControlCategory': timeControlCategory.name,
    'pgn': pgn,
    'openingName': openingName,
    'termination': termination,
  };

  factory ChessGameSummary.fromJson(Map<String, dynamic> json) {
    return ChessGameSummary(
      id: json['id'] as String,
      platform: GamePlatform.values.byName(json['platform'] as String),
      url: json['url'] as String,
      whiteUsername: json['whiteUsername'] as String,
      blackUsername: json['blackUsername'] as String,
      whiteElo: (json['whiteElo'] as num?)?.toInt(),
      blackElo: (json['blackElo'] as num?)?.toInt(),
      userSide: ChessSide.values.byName(json['userSide'] as String),
      result: json['result'] as String,
      playedAt: DateTime.parse(json['playedAt'] as String),
      timeControlLabel: json['timeControlLabel'] as String,
      timeControlCategory: TimeControlCategory.values.byName(
        json['timeControlCategory'] as String,
      ),
      pgn: json['pgn'] as String,
      openingName: json['openingName'] as String?,
      termination: json['termination'] as String?,
    );
  }
}

/// Connected account info persisted locally.
class ConnectedAccount {
  const ConnectedAccount({
    required this.platform,
    required this.username,
    this.accessToken,
    this.isOAuthAuthenticated = false,
  });

  final GamePlatform platform;
  final String username;
  final String? accessToken;
  final bool isOAuthAuthenticated;
}
