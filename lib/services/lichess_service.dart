import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;

import '../models/chess_game.dart';

/// Handles Lichess OAuth 2.0 PKCE authentication and game export.
class LichessService {
  LichessService({http.Client? client}) : _client = client ?? http.Client();

  static const _clientId = 'super-woodpecker-app';
  static const _mobileCallbackScheme = 'super-woodpecker';
  static const _mobileRedirectUri = 'super-woodpecker://callback';

  final http.Client _client;

  static String get _redirectUri {
    if (kIsWeb) {
      return '${Uri.base.origin}/auth.html';
    }
    return _mobileRedirectUri;
  }

  static String get _callbackScheme {
    if (kIsWeb) {
      return Uri.base.scheme;
    }
    return _mobileCallbackScheme;
  }

  /// Launches Lichess OAuth 2.0 PKCE login and returns the connected account.
  Future<ConnectedAccount> authenticateWithOAuth() async {
    final verifier = _generateCodeVerifier();
    final challenge = _codeChallenge(verifier);
    final state = _generateCodeVerifier().substring(0, 24);

    final authUrl = Uri.https('lichess.org', '/oauth', {
      'response_type': 'code',
      'client_id': _clientId,
      'redirect_uri': _redirectUri,
      'scope': 'preference:read',
      'code_challenge_method': 'S256',
      'code_challenge': challenge,
      'state': state,
    });

    final resultUrl = await FlutterWebAuth2.authenticate(
      url: authUrl.toString(),
      callbackUrlScheme: _callbackScheme,
    );

    final uri = Uri.parse(resultUrl);
    if (uri.queryParameters['error'] != null) {
      throw LichessApiException(
        'Error de autenticación en Lichess: ${uri.queryParameters['error']}',
      );
    }
    final code = uri.queryParameters['code'];
    final returnedState = uri.queryParameters['state'];
    if (code == null || code.isEmpty || returnedState != state) {
      throw const LichessApiException(
        'No se recibió un código OAuth válido de Lichess.',
      );
    }

    final tokenRes = await _client.post(
      Uri.https('lichess.org', '/api/token'),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'authorization_code',
        'code': code,
        'code_verifier': verifier,
        'redirect_uri': _redirectUri,
        'client_id': _clientId,
      },
    );

    if (tokenRes.statusCode != 200) {
      throw LichessApiException(
        'No se pudo obtener el token de Lichess (HTTP ${tokenRes.statusCode}).',
      );
    }

    final tokenJson = jsonDecode(tokenRes.body) as Map<String, dynamic>;
    final accessToken = tokenJson['access_token'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw const LichessApiException(
        'Respuesta de token inválida desde Lichess.',
      );
    }

    final profileRes = await _client.get(
      Uri.https('lichess.org', '/api/account'),
      headers: {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
      },
    );

    if (profileRes.statusCode != 200) {
      throw LichessApiException(
        'No se pudo leer tu perfil de Lichess (HTTP ${profileRes.statusCode}).',
      );
    }

    final profile = jsonDecode(profileRes.body) as Map<String, dynamic>;
    final username = profile['username'] as String?;
    if (username == null || username.isEmpty) {
      throw const LichessApiException('Perfil de Lichess sin nombre de usuario.');
    }

    return ConnectedAccount(
      platform: GamePlatform.lichess,
      username: username,
      accessToken: accessToken,
      isOAuthAuthenticated: true,
    );
  }

  /// Validates an existing Lichess personal access token or public username.
  Future<ConnectedAccount> connectManual({
    String? username,
    String? personalToken,
  }) async {
    if (personalToken != null && personalToken.trim().isNotEmpty) {
      final token = personalToken.trim();
      final res = await _client.get(
        Uri.https('lichess.org', '/api/account'),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      );
      if (res.statusCode != 200) {
        throw LichessApiException(
          'Token de Lichess inválido (HTTP ${res.statusCode}).',
        );
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return ConnectedAccount(
        platform: GamePlatform.lichess,
        username: data['username'] as String,
        accessToken: token,
        isOAuthAuthenticated: true,
      );
    }

    final clean = username?.trim() ?? '';
    if (clean.isEmpty) {
      throw const LichessApiException('Ingresa un usuario de Lichess.');
    }

    final res = await _client.get(
      Uri.https('lichess.org', '/api/user/$clean'),
      headers: {'Accept': 'application/json'},
    );
    if (res.statusCode != 200) {
      throw LichessApiException(
        'Usuario "$clean" no encontrado en Lichess (HTTP ${res.statusCode}).',
      );
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return ConnectedAccount(
      platform: GamePlatform.lichess,
      username: data['username'] as String? ?? clean,
    );
  }

  /// Fetches recent games from Lichess in NDJSON format.
  Future<List<ChessGameSummary>> fetchGames(
    ConnectedAccount account, {
    int maxGames = 100,
  }) async {
    final uri = Uri.https(
      'lichess.org',
      '/api/games/user/${Uri.encodeComponent(account.username)}',
      {
        'max': maxGames.toString(),
        'pgnInJson': 'true',
        'clocks': 'true',
        'opening': 'true',
        'perfType': 'ultraBullet,bullet,blitz,rapid,classical,correspondence',
      },
    );

    final headers = <String, String>{
      'Accept': 'application/x-ndjson',
      if (account.accessToken != null && account.accessToken!.isNotEmpty)
        'Authorization': 'Bearer ${account.accessToken}',
    };

    final res = await _client.get(uri, headers: headers);
    if (res.statusCode != 200) {
      throw LichessApiException(
        'Error al descargar partidas de Lichess (HTTP ${res.statusCode}).',
      );
    }

    final games = <ChessGameSummary>[];
    for (final line in const LineSplitter().convert(res.body)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parsed = parseLichessGameJson(
        jsonDecode(trimmed) as Map<String, dynamic>,
        account.username,
      );
      if (parsed != null) games.add(parsed);
    }
    return games;
  }

  static ChessGameSummary? parseLichessGameJson(
    Map<String, dynamic> json,
    String authenticatedUsername,
  ) {
    final variant = json['variant'] as String? ?? 'standard';
    if (variant != 'standard') return null;

    final pgn = json['pgn'] as String?;
    final id = json['id'] as String?;
    if (pgn == null || pgn.isEmpty || id == null) return null;

    final players = json['players'] as Map<String, dynamic>? ?? const {};
    final white = players['white'] as Map<String, dynamic>? ?? const {};
    final black = players['black'] as Map<String, dynamic>? ?? const {};

    final whiteUser =
        (white['user'] as Map<String, dynamic>?)?['name'] as String? ??
        'Anónimo';
    final blackUser =
        (black['user'] as Map<String, dynamic>?)?['name'] as String? ??
        'Anónimo';

    final userLower = authenticatedUsername.toLowerCase();
    final userSide =
        blackUser.toLowerCase() == userLower ? ChessSide.black : ChessSide.white;

    final winner = json['winner'] as String?;
    final status = json['status'] as String?;
    final String result;
    if (winner == 'white') {
      result = '1-0';
    } else if (winner == 'black') {
      result = '0-1';
    } else if (status == 'draw' || status == 'stalemate') {
      result = '1/2-1/2';
    } else {
      result = '*';
    }

    final createdAtMs = (json['createdAt'] as num?)?.toInt() ?? 0;
    final playedAt = DateTime.fromMillisecondsSinceEpoch(createdAtMs);

    final speed = json['speed'] as String? ?? 'blitz';
    final category = _mapSpeed(speed);

    final clock = json['clock'] as Map<String, dynamic>?;
    final String timeLabel;
    if (clock != null) {
      final initialSec = ((clock['initial'] as num?) ?? 0).toInt();
      final inc = ((clock['increment'] as num?) ?? 0).toInt();
      final mins = initialSec ~/ 60;
      timeLabel = '$mins+$inc';
    } else {
      timeLabel = speed;
    }

    final opening = (json['opening'] as Map<String, dynamic>?)?['name'] as String?;

    return ChessGameSummary(
      id: id,
      platform: GamePlatform.lichess,
      url: 'https://lichess.org/$id',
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
      openingName: opening,
      termination: status,
    );
  }

  static TimeControlCategory _mapSpeed(String speed) {
    return switch (speed) {
      'ultraBullet' || 'bullet' => TimeControlCategory.bullet,
      'blitz' => TimeControlCategory.blitz,
      'rapid' => TimeControlCategory.rapid,
      _ => TimeControlCategory.classical,
    };
  }

  static String _generateCodeVerifier() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static String _codeChallenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }
}

class LichessApiException implements Exception {
  const LichessApiException(this.message);
  final String message;

  @override
  String toString() => message;
}
