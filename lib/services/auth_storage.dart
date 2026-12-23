import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/analysis_models.dart';
import '../models/chess_game.dart';
import '../models/collection_models.dart';

/// Persists connected Lichess / Chess.com credentials and analysis settings.
class AuthStorage {
  static const _kLichessUsername = 'lichess_username';
  static const _kLichessToken = 'lichess_token';
  static const _kLichessOAuth = 'lichess_oauth';
  static const _kChessComUsername = 'chesscom_username';
  // Usernames typed by the user, remembered independently of the connected
  // session so they can be prefilled next time (even after disconnecting).
  static const _kRememberedLichessUsername = 'remembered_lichess_username';
  static const _kRememberedChessComUsername = 'remembered_chesscom_username';
  static const _kMaiaElo = 'analysis_maia_elo';
  static const _kCoveragePercent = 'analysis_coverage_percent';
  static const _kStockfishDepth = 'analysis_stockfish_depth';
  static const _kCollections = 'game_collections_v1';
  static const _kDeletedCollections = 'deleted_game_collections_v1';
  static const _kCollectedAnalyses = 'collected_analyses_v1';
  static const _kSupabaseUrl = 'supabase_url';
  static const _kSupabaseAnonKey = 'supabase_anon_key';

  Future<ConnectedAccount?> loadLichessAccount() async {
    final prefs = await SharedPreferences.getInstance();
    final username = prefs.getString(_kLichessUsername);
    if (username == null || username.isEmpty) return null;
    return ConnectedAccount(
      platform: GamePlatform.lichess,
      username: username,
      accessToken: prefs.getString(_kLichessToken),
      isOAuthAuthenticated: prefs.getBool(_kLichessOAuth) ?? false,
    );
  }

  Future<void> saveLichessAccount(ConnectedAccount account) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLichessUsername, account.username);
    await prefs.setString(_kRememberedLichessUsername, account.username);
    if (account.accessToken != null && account.accessToken!.isNotEmpty) {
      await prefs.setString(_kLichessToken, account.accessToken!);
    } else {
      await prefs.remove(_kLichessToken);
    }
    await prefs.setBool(_kLichessOAuth, account.isOAuthAuthenticated);
  }

  // Note: disconnecting clears the session/token but intentionally keeps
  // the remembered username so it can be prefilled on the next login.
  Future<void> clearLichessAccount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kLichessUsername);
    await prefs.remove(_kLichessToken);
    await prefs.remove(_kLichessOAuth);
  }

  Future<ConnectedAccount?> loadChessComAccount() async {
    final prefs = await SharedPreferences.getInstance();
    final username = prefs.getString(_kChessComUsername);
    if (username == null || username.isEmpty) return null;
    return ConnectedAccount(
      platform: GamePlatform.chessCom,
      username: username,
    );
  }

  Future<void> saveChessComAccount(ConnectedAccount account) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kChessComUsername, account.username);
    await prefs.setString(_kRememberedChessComUsername, account.username);
  }

  // Like Lichess, disconnecting keeps the remembered Chess.com username.
  Future<void> clearChessComAccount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kChessComUsername);
  }

  /// Last Lichess username typed by the user, or the connected one as fallback.
  Future<String?> loadRememberedLichessUsername() async {
    final prefs = await SharedPreferences.getInstance();
    final remembered = prefs.getString(_kRememberedLichessUsername)?.trim();
    if (remembered != null && remembered.isNotEmpty) return remembered;
    final connected = prefs.getString(_kLichessUsername)?.trim();
    return (connected != null && connected.isNotEmpty) ? connected : null;
  }

  Future<void> saveRememberedLichessUsername(String username) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = username.trim();
    if (clean.isEmpty) {
      await prefs.remove(_kRememberedLichessUsername);
    } else {
      await prefs.setString(_kRememberedLichessUsername, clean);
    }
  }

  /// Last Chess.com username typed by the user, or the connected one as fallback.
  Future<String?> loadRememberedChessComUsername() async {
    final prefs = await SharedPreferences.getInstance();
    final remembered = prefs.getString(_kRememberedChessComUsername)?.trim();
    if (remembered != null && remembered.isNotEmpty) return remembered;
    final connected = prefs.getString(_kChessComUsername)?.trim();
    return (connected != null && connected.isNotEmpty) ? connected : null;
  }

  Future<void> saveRememberedChessComUsername(String username) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = username.trim();
    if (clean.isEmpty) {
      await prefs.remove(_kRememberedChessComUsername);
    } else {
      await prefs.setString(_kRememberedChessComUsername, clean);
    }
  }

  Future<AnalysisConfig> loadAnalysisConfig() async {
    const defaults = AnalysisConfig();
    final prefs = await SharedPreferences.getInstance();
    return AnalysisConfig(
      maiaElo: (prefs.getInt(_kMaiaElo) ?? defaults.maiaElo).clamp(600, 2600),
      coveragePercent:
          (prefs.getDouble(_kCoveragePercent) ?? defaults.coveragePercent)
              .clamp(5.0, 100.0),
      stockfishDepth:
          (prefs.getInt(_kStockfishDepth) ?? defaults.stockfishDepth).clamp(
            6,
            18,
          ),
    );
  }

  Future<void> saveAnalysisConfig(AnalysisConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kMaiaElo, config.maiaElo);
    await prefs.setDouble(_kCoveragePercent, config.coveragePercent);
    await prefs.setInt(_kStockfishDepth, config.stockfishDepth);
  }

  Future<List<GameCollection>> loadCollections() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kCollections);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => GameCollection.fromJson(e as Map<String, dynamic>))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCollections(List<GameCollection> collections) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      collections.map((c) => c.toJson()).toList(growable: false),
    );
    await prefs.setString(_kCollections, encoded);
  }

  Future<Map<String, GameAnalysisResult>> loadCollectedAnalyses() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kCollectedAnalyses);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final result = <String, GameAnalysisResult>{};
      for (final entry in decoded.entries) {
        result[entry.key] = GameAnalysisResult.fromJson(
          entry.value as Map<String, dynamic>,
        );
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveCollectedAnalyses(
    Map<String, GameAnalysisResult> analyses,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (analyses.isEmpty) {
      await prefs.remove(_kCollectedAnalyses);
      return;
    }
    final encoded = jsonEncode({
      for (final entry in analyses.entries) entry.key: entry.value.toJson(),
    });
    await prefs.setString(_kCollectedAnalyses, encoded);
  }

  Future<Map<String, DateTime>> loadDeletedCollections() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kDeletedCollections);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          entry.key: DateTime.parse(entry.value as String),
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveDeletedCollections(Map<String, DateTime> deleted) async {
    final prefs = await SharedPreferences.getInstance();
    if (deleted.isEmpty) {
      await prefs.remove(_kDeletedCollections);
      return;
    }
    final encoded = jsonEncode({
      for (final entry in deleted.entries)
        entry.key: entry.value.toUtc().toIso8601String(),
    });
    await prefs.setString(_kDeletedCollections, encoded);
  }

  Future<({String? url, String? anonKey})> loadSupabaseConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_kSupabaseUrl)?.trim();
    final key = prefs.getString(_kSupabaseAnonKey)?.trim();
    return (
      url: (url != null && url.isNotEmpty) ? url : null,
      anonKey: (key != null && key.isNotEmpty) ? key : null,
    );
  }

  Future<void> saveSupabaseConfig({
    required String url,
    required String anonKey,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSupabaseUrl, url.trim());
    await prefs.setString(_kSupabaseAnonKey, anonKey.trim());
  }
}
