import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/analysis_models.dart';
import '../models/chess_game.dart';
import '../models/collection_models.dart';

/// Authenticated cloud user summary.
class CloudUser {
  const CloudUser({
    required this.id,
    this.email,
    this.provider,
  });

  final String id;
  final String? email;
  final String? provider;
}

/// Remote collection row including optional soft-delete timestamp.
class RemoteCollectionRecord {
  const RemoteCollectionRecord({
    required this.collection,
    this.deletedAt,
  });

  final GameCollection collection;
  final DateTime? deletedAt;
}

/// Snapshot fetched from the cloud database for the signed-in user.
class CloudSyncPayload {
  const CloudSyncPayload({
    required this.collections,
    required this.analyses,
    this.analysisConfig,
    this.lichessUsername,
    this.chessComUsername,
  });

  final List<RemoteCollectionRecord> collections;
  final Map<String, GameAnalysisResult> analyses;
  final AnalysisConfig? analysisConfig;
  final String? lichessUsername;
  final String? chessComUsername;
}

class CloudAuthException implements Exception {
  const CloudAuthException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Abstraction over cloud auth and sync (Supabase in production, fakes in tests).
abstract class CloudSyncService {
  bool get isConfigured;
  bool get hasCompileTimeConfig;
  String? get activeUrl;
  CloudUser? get currentUser;
  Stream<CloudUser?> get onAuthStateChanged;
  Stream<String> get onAuthError;

  Future<void> initialize({String? url, String? anonKey});

  Future<CloudUser> signInWithEmail(String email, String password);

  Future<({CloudUser? user, bool needsEmailConfirmation})> signUpWithEmail(
    String email,
    String password,
  );

  Future<void> signInWithGoogle();

  Future<void> resetPasswordForEmail(String email);

  Future<void> signOut();

  Future<CloudSyncPayload> fetchUserData();

  Future<void> upsertCollection(GameCollection collection);

  Future<void> softDeleteCollection(String collectionId, DateTime deletedAt);

  Future<void> upsertCollectedAnalysis(
    String cacheKey,
    GameAnalysisResult result,
  );

  Future<void> upsertUserProfile({
    AnalysisConfig? analysisConfig,
    String? lichessUsername,
    String? chessComUsername,
  });

  void dispose();
}

/// Supabase-backed implementation of [CloudSyncService] supporting Web & Mobile.
class SupabaseCloudSyncService implements CloudSyncService {
  static const envUrl = String.fromEnvironment('SUPABASE_URL');
  static const envAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const mobileRedirectUri = 'super-woodpecker://login-callback';

  final _authController = StreamController<CloudUser?>.broadcast();
  final _authErrorController = StreamController<String>.broadcast();
  StreamSubscription<AuthState>? _authSub;
  bool _initialized = false;
  String? _activeUrl;

  @override
  bool get hasCompileTimeConfig =>
      envUrl.trim().isNotEmpty && envAnonKey.trim().isNotEmpty;

  @override
  bool get isConfigured => _initialized;

  @override
  String? get activeUrl => _activeUrl;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  CloudUser? get currentUser {
    if (!_initialized) return null;
    final user = _client.auth.currentUser;
    if (user == null) return null;
    return _mapUser(user);
  }

  @override
  Stream<CloudUser?> get onAuthStateChanged => _authController.stream;

  @override
  Stream<String> get onAuthError => _authErrorController.stream;

  static CloudUser _mapUser(User user) {
    final provider = user.appMetadata['provider'] as String?;
    return CloudUser(
      id: user.id,
      email: user.email,
      provider: provider,
    );
  }

  static String? _extractWebAuthError(Uri uri) {
    final fromQuery =
        uri.queryParameters['error_description'] ?? uri.queryParameters['error'];
    if (fromQuery != null && fromQuery.trim().isNotEmpty) {
      return fromQuery.trim();
    }
    final frag = uri.fragment;
    if (frag.contains('error=') || frag.contains('error_description=')) {
      try {
        final raw =
            frag.contains('?') ? frag.substring(frag.indexOf('?') + 1) : frag;
        final fragParams = Uri.splitQueryString(raw);
        final fromFrag =
            fragParams['error_description'] ?? fragParams['error'];
        if (fromFrag != null && fromFrag.trim().isNotEmpty) {
          return fromFrag.trim();
        }
      } catch (_) {}
    }
    return null;
  }

  void _emitAuthError(Object error) {
    if (_authErrorController.isClosed) return;
    final message = error is AuthException ? error.message : error.toString();
    _authErrorController.add(message);
  }

  @override
  Future<void> initialize({String? url, String? anonKey}) async {
    final effectiveUrl = (url != null && url.trim().isNotEmpty)
        ? url.trim()
        : envUrl.trim();
    final effectiveKey = (anonKey != null && anonKey.trim().isNotEmpty)
        ? anonKey.trim()
        : envAnonKey.trim();

    if (effectiveUrl.isEmpty || effectiveKey.isEmpty) {
      return;
    }

    if (_initialized) {
      return;
    }

    await Supabase.initialize(
      url: effectiveUrl,
      publishableKey: effectiveKey,
    );
    _initialized = true;
    _activeUrl = effectiveUrl;

    _authSub?.cancel();
    _authSub = _client.auth.onAuthStateChange.listen(
      (state) {
        final user = state.session?.user ?? _client.auth.currentUser;
        if (!_authController.isClosed) {
          _authController.add(user != null ? _mapUser(user) : null);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _emitAuthError(error);
      },
    );

    if (kIsWeb && _client.auth.currentUser == null) {
      final webError = _extractWebAuthError(Uri.base);
      if (webError != null) {
        _emitAuthError(webError);
      }
    }
  }

  void _ensureReady() {
    if (!_initialized) {
      throw const CloudAuthException(
        'Supabase no está configurado en esta compilación.',
      );
    }
  }

  @override
  Future<CloudUser> signInWithEmail(String email, String password) async {
    _ensureReady();
    try {
      final res = await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final user = res.user ?? _client.auth.currentUser;
      if (user == null) {
        throw const CloudAuthException('No se pudo iniciar sesión.');
      }
      return _mapUser(user);
    } on AuthException catch (e) {
      throw CloudAuthException(e.message);
    }
  }

  @override
  Future<({CloudUser? user, bool needsEmailConfirmation})> signUpWithEmail(
    String email,
    String password,
  ) async {
    _ensureReady();
    try {
      final redirectTo = kIsWeb ? Uri.base.origin : mobileRedirectUri;
      final res = await _client.auth.signUp(
        email: email.trim(),
        password: password,
        emailRedirectTo: redirectTo,
      );
      final user = res.user;
      final needsConfirm = res.session == null;
      return (
        user: user != null ? _mapUser(user) : null,
        needsEmailConfirmation: needsConfirm,
      );
    } on AuthException catch (e) {
      throw CloudAuthException(e.message);
    }
  }

  @override
  Future<void> signInWithGoogle() async {
    _ensureReady();
    try {
      final redirectTo = kIsWeb ? Uri.base.origin : mobileRedirectUri;
      await _client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: redirectTo,
        authScreenLaunchMode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
      );
    } on AuthException catch (e) {
      throw CloudAuthException(e.message);
    }
  }

  @override
  Future<void> resetPasswordForEmail(String email) async {
    _ensureReady();
    try {
      final redirectTo = kIsWeb ? Uri.base.origin : mobileRedirectUri;
      await _client.auth.resetPasswordForEmail(
        email.trim(),
        redirectTo: redirectTo,
      );
    } on AuthException catch (e) {
      throw CloudAuthException(e.message);
    }
  }

  @override
  Future<void> signOut() async {
    if (!_initialized) return;
    await _client.auth.signOut();
  }

  @override
  Future<CloudSyncPayload> fetchUserData() async {
    _ensureReady();
    final user = _client.auth.currentUser;
    if (user == null) {
      throw const CloudAuthException('No hay sesión activa en la nube.');
    }

    final profileRow = await _client
        .from('user_profiles')
        .select()
        .eq('user_id', user.id)
        .maybeSingle();

    AnalysisConfig? config;
    String? lichessUser;
    String? chessComUser;
    if (profileRow != null) {
      final cfgRaw = profileRow['analysis_config'];
      if (cfgRaw is Map<String, dynamic>) {
        config = AnalysisConfig.fromJson(cfgRaw);
      }
      lichessUser = profileRow['lichess_username'] as String?;
      chessComUser = profileRow['chesscom_username'] as String?;
    }

    final collectionRows = await _client
        .from('collections')
        .select()
        .eq('user_id', user.id);

    final collections = <RemoteCollectionRecord>[];
    for (final row in collectionRows) {
      final gamesRaw = (row['games'] as List<dynamic>? ?? const []);
      final games = gamesRaw
          .map((e) => ChessGameSummary.fromJson(e as Map<String, dynamic>))
          .toList(growable: false);
      final rawIdx = (row['current_game_index'] as num?)?.toInt() ?? 0;
      final clampedIdx = games.isEmpty ? 0 : rawIdx.clamp(0, games.length - 1);
      final col = GameCollection(
        id: row['id'] as String,
        name: row['name'] as String,
        games: List.unmodifiable(games),
        currentGameIndex: clampedIdx,
        currentMistakeIndex:
            ((row['current_mistake_index'] as num?)?.toInt() ?? 0).clamp(
              0,
              10000,
            ),
        completedCycles:
            ((row['completed_cycles'] as num?)?.toInt() ?? 0).clamp(0, 1000000),
        createdAt: DateTime.parse(row['created_at'] as String),
        updatedAt: DateTime.parse(row['updated_at'] as String),
      );
      final deletedRaw = row['deleted_at'] as String?;
      collections.add(
        RemoteCollectionRecord(
          collection: col,
          deletedAt: deletedRaw != null ? DateTime.parse(deletedRaw) : null,
        ),
      );
    }

    final analysisRows = await _client
        .from('collected_analyses')
        .select()
        .eq('user_id', user.id);

    final analyses = <String, GameAnalysisResult>{};
    for (final row in analysisRows) {
      final key = row['cache_key'] as String;
      final resRaw = row['result'];
      if (resRaw is Map<String, dynamic>) {
        analyses[key] = GameAnalysisResult.fromJson(resRaw);
      }
    }

    return CloudSyncPayload(
      collections: collections,
      analyses: analyses,
      analysisConfig: config,
      lichessUsername: lichessUser,
      chessComUsername: chessComUser,
    );
  }

  @override
  Future<void> upsertCollection(GameCollection collection) async {
    if (!_initialized) return;
    final user = _client.auth.currentUser;
    if (user == null) return;

    await _client.from('collections').upsert({
      'user_id': user.id,
      'id': collection.id,
      'name': collection.name,
      'games': collection.games.map((g) => g.toJson()).toList(growable: false),
      'current_game_index': collection.safeCurrentGameIndex,
      'current_mistake_index': collection.currentMistakeIndex,
      'completed_cycles': collection.completedCycles,
      'created_at': collection.createdAt.toUtc().toIso8601String(),
      'updated_at': collection.updatedAt.toUtc().toIso8601String(),
      'deleted_at': null,
    }, onConflict: 'user_id,id');
  }

  @override
  Future<void> softDeleteCollection(
    String collectionId,
    DateTime deletedAt,
  ) async {
    if (!_initialized) return;
    final user = _client.auth.currentUser;
    if (user == null) return;

    await _client.from('collections').upsert({
      'user_id': user.id,
      'id': collectionId,
      'name': '',
      'games': const <dynamic>[],
      'updated_at': deletedAt.toUtc().toIso8601String(),
      'deleted_at': deletedAt.toUtc().toIso8601String(),
    }, onConflict: 'user_id,id');
  }

  @override
  Future<void> upsertCollectedAnalysis(
    String cacheKey,
    GameAnalysisResult result,
  ) async {
    if (!_initialized) return;
    final user = _client.auth.currentUser;
    if (user == null) return;

    await _client.from('collected_analyses').upsert({
      'user_id': user.id,
      'cache_key': cacheKey,
      'game_id': result.gameId,
      'result': result.toJson(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id,cache_key');
  }

  @override
  Future<void> upsertUserProfile({
    AnalysisConfig? analysisConfig,
    String? lichessUsername,
    String? chessComUsername,
  }) async {
    if (!_initialized) return;
    final user = _client.auth.currentUser;
    if (user == null) return;

    final payload = <String, dynamic>{
      'user_id': user.id,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      if (analysisConfig != null) 'analysis_config': analysisConfig.toJson(),
      'lichess_username': ?lichessUsername,
      'chesscom_username': ?chessComUsername,
    };
    await _client.from('user_profiles').upsert(payload, onConflict: 'user_id');
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _authController.close();
    _authErrorController.close();
  }
}
