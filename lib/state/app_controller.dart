import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engines/maia3_engine.dart';
import '../engines/stockfish_engine.dart';
import '../models/analysis_models.dart';
import '../models/chess_game.dart';
import '../models/collection_models.dart';
import '../services/auth_storage.dart';
import '../services/chesscom_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/game_analyzer.dart';
import '../services/game_repository.dart';
import '../services/lichess_service.dart';

/// Global application state: connected accounts, games list, filters, and analysis cache.
class AppController extends ChangeNotifier {
  AppController({
    AuthStorage? storage,
    LichessService? lichessService,
    ChessComService? chessComService,
    GameRepository? repository,
    Maia3Engine? maiaEngine,
    StockfishEngine? stockfishEngine,
    CloudSyncService? cloudSyncService,
  }) : _storage = storage ?? AuthStorage(),
       _lichess = lichessService ?? LichessService(),
       _chessCom = chessComService ?? ChessComService(),
       _maiaEngine = maiaEngine ?? Maia3Engine(),
       _stockfishEngine = stockfishEngine ?? StockfishEngine(),
       _cloud = cloudSyncService ?? SupabaseCloudSyncService() {
    _repository =
        repository ??
        GameRepository(lichessService: _lichess, chessComService: _chessCom);
    _analyzer = GameAnalyzer(
      maiaEngine: _maiaEngine,
      stockfishEngine: _stockfishEngine,
    );
  }

  final AuthStorage _storage;
  final LichessService _lichess;
  final ChessComService _chessCom;
  late final GameRepository _repository;
  final Maia3Engine _maiaEngine;
  final StockfishEngine _stockfishEngine;
  late final GameAnalyzer _analyzer;
  final CloudSyncService _cloud;
  StreamSubscription<CloudUser?>? _cloudAuthSub;
  StreamSubscription<String>? _cloudAuthErrorSub;
  bool _cloudInitAttempted = false;
  bool _disposed = false;

  ConnectedAccount? lichessAccount;
  ConnectedAccount? chessComAccount;

  /// Last usernames typed by the user, remembered across sessions.
  String? rememberedLichessUsername;
  String? rememberedChessComUsername;
  AnalysisConfig analysisConfig = const AnalysisConfig();

  List<ChessGameSummary> allGames = const [];
  Set<TimeControlCategory> selectedCategories = const {};
  GamePlatform? selectedPlatform;
  bool newestFirst = true;

  bool isLoadingGames = false;
  String? loadError;
  final List<String> partialErrors = [];

  final Map<String, GameAnalysisResult> _analysisCache = {};
  List<GameCollection> collections = const [];
  Map<String, DateTime> _deletedCollections = {};

  bool isInitialized = false;
  bool isSyncingCloud = false;
  Future<void>? _syncFuture;
  String? cloudSyncError;
  DateTime? lastSyncedAt;

  bool get isCloudConfigured => _cloud.isConfigured;
  bool get hasCompileTimeCloudConfig => _cloud.hasCompileTimeConfig;
  String? get cloudProjectUrl => _cloud.activeUrl;
  CloudUser? get cloudUser => _cloud.currentUser;
  bool get isCloudSignedIn => _cloud.currentUser != null;

  /// True when Supabase is configured and the user must authenticate before
  /// accessing protected app routes.
  bool get requiresAuthForProtectedRoutes =>
      isCloudConfigured && !isCloudSignedIn;

  bool get canAccessProtectedRoutes => !requiresAuthForProtectedRoutes;

  bool get hasAnyAccount => lichessAccount != null || chessComAccount != null;

  List<ChessGameSummary> get visibleGames => GameRepository.filterAndSort(
    allGames,
    categories: selectedCategories,
    platform: selectedPlatform,
    newestFirst: newestFirst,
  );

  String _cacheKey(ChessGameSummary game, AnalysisConfig config) =>
      '${game.uniqueKey}|${config.maiaElo}|${config.coveragePercent.toStringAsFixed(1)}|${config.stockfishDepth}';

  GameAnalysisResult? getCachedAnalysis(ChessGameSummary game) =>
      _analysisCache[_cacheKey(game, analysisConfig)];

  GameCollection? getCollectionById(String id) {
    for (final c in collections) {
      if (c.id == id) return c;
    }
    return null;
  }

  List<GameCollection> collectionsContainingGame(ChessGameSummary game) {
    final key = game.uniqueKey;
    return collections
        .where((c) => c.containsGame(key))
        .toList(growable: false);
  }

  bool isGameInAnyCollection(ChessGameSummary game) =>
      collections.any((c) => c.containsGame(game.uniqueKey));

  /// Initializes Supabase before the first frame when compile-time credentials
  /// are provided so OAuth deep links and web callbacks are handled on startup.
  Future<void> initCloud() async {
    if (_cloudInitAttempted) return;
    _cloudInitAttempted = true;
    _attachCloudAuthListener();
    final savedSupabase = await _storage.loadSupabaseConfig();
    try {
      await _cloud.initialize(
        url: savedSupabase.url,
        anonKey: savedSupabase.anonKey,
      );
    } catch (e) {
      cloudSyncError = e.toString();
    }
  }

  Future<void> init() async {
    lichessAccount = await _storage.loadLichessAccount();
    chessComAccount = await _storage.loadChessComAccount();
    rememberedLichessUsername = await _storage.loadRememberedLichessUsername();
    rememberedChessComUsername = await _storage
        .loadRememberedChessComUsername();
    analysisConfig = await _storage.loadAnalysisConfig();
    collections = await _storage.loadCollections();
    _deletedCollections = Map<String, DateTime>.from(
      await _storage.loadDeletedCollections(),
    );
    final persistedAnalyses = await _storage.loadCollectedAnalyses();
    _analysisCache.addAll(persistedAnalyses);

    try {
      if (!_cloudInitAttempted) {
        await initCloud();
      } else {
        _attachCloudAuthListener();
      }
    } finally {
      isInitialized = true;
    }

    if (!_disposed) notifyListeners();

    if (_cloud.currentUser != null) {
      await syncWithCloud();
    }
    if (hasAnyAccount) {
      await refreshGames();
    }
  }

  void _attachCloudAuthListener() {
    _cloudAuthSub?.cancel();
    _cloudAuthSub = _cloud.onAuthStateChanged.listen((user) {
      if (_disposed) return;
      if (user != null) {
        cloudSyncError = null;
        notifyListeners();
        unawaited(syncWithCloud());
      } else {
        notifyListeners();
      }
    });
    _cloudAuthErrorSub?.cancel();
    _cloudAuthErrorSub = _cloud.onAuthError.listen((message) {
      if (_disposed) return;
      cloudSyncError = message;
      notifyListeners();
    });
  }

  Future<void> configureSupabase({
    required String url,
    required String anonKey,
  }) async {
    final cleanUrl = url.trim();
    final cleanKey = anonKey.trim();
    if (cleanUrl.isEmpty || cleanKey.isEmpty) {
      throw const CloudAuthException(
        'Ingresa tanto la URL del proyecto como la clave pública (anon key).',
      );
    }
    await _storage.saveSupabaseConfig(url: cleanUrl, anonKey: cleanKey);
    _attachCloudAuthListener();
    await _cloud.initialize(url: cleanUrl, anonKey: cleanKey);
    cloudSyncError = null;
    notifyListeners();
  }

  Future<void> signInWithEmail(String email, String password) async {
    cloudSyncError = null;
    await _cloud.signInWithEmail(email, password);
    await syncWithCloud();
  }

  Future<bool> signUpWithEmail(String email, String password) async {
    cloudSyncError = null;
    final res = await _cloud.signUpWithEmail(email, password);
    if (!res.needsEmailConfirmation && _cloud.currentUser != null) {
      await syncWithCloud();
    } else {
      notifyListeners();
    }
    return res.needsEmailConfirmation;
  }

  Future<void> signInWithGoogle() async {
    cloudSyncError = null;
    await _cloud.signInWithGoogle();
  }

  Future<void> resetPasswordForEmail(String email) async {
    cloudSyncError = null;
    await _cloud.resetPasswordForEmail(email);
  }

  Future<void> signOutCloud() async {
    await _cloud.signOut();
    cloudSyncError = null;
    lastSyncedAt = null;
    notifyListeners();
  }

  Future<void> syncWithCloud() {
    if (!_cloud.isConfigured || _cloud.currentUser == null) {
      return Future.value();
    }
    if (_syncFuture != null) {
      return _syncFuture!;
    }
    final future = _performCloudSync();
    _syncFuture = future;
    return future;
  }

  Future<void> _performCloudSync() async {
    isSyncingCloud = true;
    cloudSyncError = null;
    if (!_disposed) notifyListeners();

    try {
      final remote = await _cloud.fetchUserData();

      // Merge collections (last-write-wins by updatedAt + soft-delete tracking)
      final localById = {for (final c in collections) c.id: c};
      final remoteById = {
        for (final r in remote.collections) r.collection.id: r,
      };
      final allIds = <String>{
        ...localById.keys,
        ...remoteById.keys,
        ..._deletedCollections.keys,
      };

      final merged = <GameCollection>[];
      final collectionsToPush = <GameCollection>[];
      final deletionsToPush = <String, DateTime>{};

      for (final id in allIds) {
        final local = localById[id];
        final remoteRec = remoteById[id];
        final localDel = _deletedCollections[id];
        final remoteDel = remoteRec?.deletedAt;

        if (remoteDel != null) {
          if (local != null && local.updatedAt.isAfter(remoteDel)) {
            merged.add(local);
            collectionsToPush.add(local);
          } else {
            _deletedCollections[id] = remoteDel;
          }
          continue;
        }

        if (localDel != null && local == null) {
          if (remoteRec != null &&
              remoteRec.collection.updatedAt.isAfter(localDel)) {
            merged.add(remoteRec.collection);
            _deletedCollections.remove(id);
          } else {
            deletionsToPush[id] = localDel;
          }
          continue;
        }

        if (local != null && remoteRec == null) {
          merged.add(local);
          collectionsToPush.add(local);
        } else if (local == null && remoteRec != null) {
          merged.add(remoteRec.collection);
        } else if (local != null && remoteRec != null) {
          if (local.updatedAt.isAfter(remoteRec.collection.updatedAt)) {
            merged.add(local);
            collectionsToPush.add(local);
          } else {
            merged.add(remoteRec.collection);
          }
        }
      }

      merged.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      collections = merged;
      await _persistCollections();
      await _storage.saveDeletedCollections(_deletedCollections);

      // Merge collected analyses
      final collectedGameKeys = <String>{
        for (final c in collections)
          for (final g in c.games) g.uniqueKey,
      };
      final analysesToPush = <String, GameAnalysisResult>{};
      for (final entry in remote.analyses.entries) {
        if (collectedGameKeys.contains(entry.value.gameId)) {
          _analysisCache.putIfAbsent(entry.key, () => entry.value);
        }
      }
      for (final entry in _analysisCache.entries) {
        if (collectedGameKeys.contains(entry.value.gameId) &&
            !remote.analyses.containsKey(entry.key)) {
          analysesToPush[entry.key] = entry.value;
        }
      }
      await _persistCollectedAnalyses();

      // Merge profile settings (analysisConfig & remembered usernames)
      var profileNeedsPush = false;
      if (remote.analysisConfig != null) {
        analysisConfig = remote.analysisConfig!;
        await _storage.saveAnalysisConfig(analysisConfig);
      } else {
        profileNeedsPush = true;
      }
      if ((rememberedLichessUsername == null ||
              rememberedLichessUsername!.isEmpty) &&
          remote.lichessUsername != null &&
          remote.lichessUsername!.isNotEmpty) {
        rememberedLichessUsername = remote.lichessUsername;
        await _storage.saveRememberedLichessUsername(remote.lichessUsername!);
      } else if (rememberedLichessUsername != null &&
          rememberedLichessUsername != remote.lichessUsername) {
        profileNeedsPush = true;
      }
      if ((rememberedChessComUsername == null ||
              rememberedChessComUsername!.isEmpty) &&
          remote.chessComUsername != null &&
          remote.chessComUsername!.isNotEmpty) {
        rememberedChessComUsername = remote.chessComUsername;
        await _storage.saveRememberedChessComUsername(remote.chessComUsername!);
      } else if (rememberedChessComUsername != null &&
          rememberedChessComUsername != remote.chessComUsername) {
        profileNeedsPush = true;
      }

      // Push local changes to Supabase
      for (final c in collectionsToPush) {
        await _cloud.upsertCollection(c);
      }
      for (final entry in deletionsToPush.entries) {
        await _cloud.softDeleteCollection(entry.key, entry.value);
      }
      for (final entry in analysesToPush.entries) {
        await _cloud.upsertCollectedAnalysis(entry.key, entry.value);
      }
      if (profileNeedsPush) {
        await _cloud.upsertUserProfile(
          analysisConfig: analysisConfig,
          lichessUsername: rememberedLichessUsername,
          chessComUsername: rememberedChessComUsername,
        );
      }

      lastSyncedAt = DateTime.now();
    } catch (e) {
      cloudSyncError = e.toString();
    } finally {
      isSyncingCloud = false;
      _syncFuture = null;
      if (!_disposed) notifyListeners();
    }
  }

  void _pushCollectionInBackground(GameCollection collection) {
    if (!_cloud.isConfigured || _cloud.currentUser == null) return;
    unawaited(
      _cloud.upsertCollection(collection).catchError((Object e) {
        cloudSyncError = e.toString();
      }),
    );
  }

  void _pushCollectionDeletionInBackground(
    String collectionId,
    DateTime deletedAt,
  ) {
    if (!_cloud.isConfigured || _cloud.currentUser == null) return;
    unawaited(
      _cloud.softDeleteCollection(collectionId, deletedAt).catchError((
        Object e,
      ) {
        cloudSyncError = e.toString();
      }),
    );
  }

  void _pushAnalysesForGameInBackground(String gameUniqueKey) {
    if (!_cloud.isConfigured || _cloud.currentUser == null) return;
    for (final entry in _analysisCache.entries) {
      if (entry.value.gameId == gameUniqueKey) {
        unawaited(
          _cloud.upsertCollectedAnalysis(entry.key, entry.value).catchError((
            Object e,
          ) {
            cloudSyncError = e.toString();
          }),
        );
      }
    }
  }

  void _pushProfileInBackground() {
    if (!_cloud.isConfigured || _cloud.currentUser == null) return;
    unawaited(
      _cloud
          .upsertUserProfile(
            analysisConfig: analysisConfig,
            lichessUsername: rememberedLichessUsername,
            chessComUsername: rememberedChessComUsername,
          )
          .catchError((Object e) {
            cloudSyncError = e.toString();
          }),
    );
  }

  /// Persists a typed Lichess username without requiring a connection.
  /// Does not notify listeners: it is only a draft for prefilling fields.
  Future<void> rememberLichessUsername(String username) async {
    final clean = username.trim();
    rememberedLichessUsername = clean.isEmpty ? null : clean;
    await _storage.saveRememberedLichessUsername(clean);
  }

  /// Persists a typed Chess.com username without requiring a connection.
  Future<void> rememberChessComUsername(String username) async {
    final clean = username.trim();
    rememberedChessComUsername = clean.isEmpty ? null : clean;
    await _storage.saveRememberedChessComUsername(clean);
  }

  Future<void> connectLichessOAuth() async {
    final account = await _lichess.authenticateWithOAuth();
    await _storage.saveLichessAccount(account);
    rememberedLichessUsername = account.username;
    lichessAccount = account;
    _pushProfileInBackground();
    notifyListeners();
    await refreshGames();
  }

  Future<void> connectLichessManual({
    String? username,
    String? personalToken,
  }) async {
    // Remember what was typed even if validation below fails.
    if (username != null && username.trim().isNotEmpty) {
      await rememberLichessUsername(username);
    }
    final account = await _lichess.connectManual(
      username: username,
      personalToken: personalToken,
    );
    await _storage.saveLichessAccount(account);
    rememberedLichessUsername = account.username;
    lichessAccount = account;
    _pushProfileInBackground();
    notifyListeners();
    await refreshGames();
  }

  Future<void> disconnectLichess() async {
    // Clears session/token only; the remembered username is kept.
    await _storage.clearLichessAccount();
    lichessAccount = null;
    allGames = allGames
        .where((g) => g.platform != GamePlatform.lichess)
        .toList(growable: false);
    notifyListeners();
  }

  Future<void> connectChessCom(String username) async {
    // Remember what was typed even if validation below fails.
    await rememberChessComUsername(username);
    final account = await _chessCom.connectUsername(username);
    await _storage.saveChessComAccount(account);
    rememberedChessComUsername = account.username;
    chessComAccount = account;
    _pushProfileInBackground();
    notifyListeners();
    await refreshGames();
  }

  Future<void> disconnectChessCom() async {
    // Clears the connection only; the remembered username is kept.
    await _storage.clearChessComAccount();
    chessComAccount = null;
    allGames = allGames
        .where((g) => g.platform != GamePlatform.chessCom)
        .toList(growable: false);
    notifyListeners();
  }

  Future<void> refreshGames() async {
    if (!hasAnyAccount) {
      allGames = const [];
      notifyListeners();
      return;
    }

    isLoadingGames = true;
    loadError = null;
    partialErrors.clear();
    notifyListeners();

    try {
      final report = await _repository.fetchAllGames(
        lichess: lichessAccount,
        chessCom: chessComAccount,
      );
      allGames = report.games;
      partialErrors.addAll(report.errors);
    } catch (e) {
      loadError = e.toString();
    } finally {
      isLoadingGames = false;
      notifyListeners();
    }
  }

  void toggleCategory(TimeControlCategory category) {
    final next = Set<TimeControlCategory>.from(selectedCategories);
    if (next.contains(category)) {
      next.remove(category);
    } else {
      next.add(category);
    }
    selectedCategories = next;
    notifyListeners();
  }

  void clearCategoryFilter() {
    selectedCategories = const {};
    notifyListeners();
  }

  void setPlatformFilter(GamePlatform? platform) {
    selectedPlatform = platform;
    notifyListeners();
  }

  void toggleSortOrder() {
    newestFirst = !newestFirst;
    notifyListeners();
  }

  Future<void> updateAnalysisConfig(AnalysisConfig next) async {
    analysisConfig = next;
    await _storage.saveAnalysisConfig(next);
    _pushProfileInBackground();
    notifyListeners();
  }

  Future<GameAnalysisResult> analyzeGame(
    ChessGameSummary game, {
    void Function(AnalysisProgress progress)? onProgress,
    bool Function()? isCancelled,
    bool forceRefresh = false,
  }) async {
    final key = _cacheKey(game, analysisConfig);
    if (!forceRefresh && _analysisCache.containsKey(key)) {
      return _analysisCache[key]!;
    }

    final result = await _analyzer.analyzeGame(
      game,
      analysisConfig,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    _analysisCache[key] = result;
    if (isGameInAnyCollection(game)) {
      await _persistCollectedAnalyses();
      _pushAnalysesForGameInBackground(game.uniqueKey);
    }
    notifyListeners();
    return result;
  }

  Future<void> _persistCollections() async {
    await _storage.saveCollections(collections);
  }

  Future<void> _persistCollectedAnalyses() async {
    final collectedKeys = <String>{
      for (final c in collections)
        for (final g in c.games) g.uniqueKey,
    };
    final toSave = <String, GameAnalysisResult>{};
    for (final entry in _analysisCache.entries) {
      if (collectedKeys.contains(entry.value.gameId)) {
        toSave[entry.key] = entry.value;
      }
    }
    await _storage.saveCollectedAnalyses(toSave);
  }

  String _generateCollectionId() =>
      'col_${DateTime.now().microsecondsSinceEpoch}_${collections.length}';

  Future<GameCollection> createCollection(
    String name, {
    ChessGameSummary? initialGame,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('El nombre de la colección no puede estar vacío.');
    }
    final now = DateTime.now();
    final created = GameCollection(
      id: _generateCollectionId(),
      name: cleanName,
      games: initialGame != null ? [initialGame] : const [],
      createdAt: now,
      updatedAt: now,
    );
    collections = [...collections, created];
    await _persistCollections();
    if (initialGame != null &&
        _analysisCache.values.any((r) => r.gameId == initialGame.uniqueKey)) {
      await _persistCollectedAnalyses();
      _pushAnalysesForGameInBackground(initialGame.uniqueKey);
    }
    _pushCollectionInBackground(created);
    notifyListeners();
    return created;
  }

  Future<bool> addGameToCollection(
    String collectionId,
    ChessGameSummary game,
  ) async {
    final idx = collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return false;
    final current = collections[idx];
    if (current.containsGame(game.uniqueKey)) return false;

    final updated = current.copyWith(
      games: [...current.games, game],
      updatedAt: DateTime.now(),
    );
    collections = [
      ...collections.sublist(0, idx),
      updated,
      ...collections.sublist(idx + 1),
    ];
    await _persistCollections();
    if (_analysisCache.values.any((r) => r.gameId == game.uniqueKey)) {
      await _persistCollectedAnalyses();
      _pushAnalysesForGameInBackground(game.uniqueKey);
    }
    _pushCollectionInBackground(updated);
    notifyListeners();
    return true;
  }

  Future<void> removeGameFromCollection(
    String collectionId,
    String gameUniqueKey,
  ) async {
    final idx = collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;
    final current = collections[idx];
    final removedIdx = current.games.indexWhere(
      (g) => g.uniqueKey == gameUniqueKey,
    );
    if (removedIdx < 0) return;

    final nextGames = [
      ...current.games.sublist(0, removedIdx),
      ...current.games.sublist(removedIdx + 1),
    ];

    var nextGameIdx = current.safeCurrentGameIndex;
    var nextMistakeIdx = current.currentMistakeIndex;
    if (nextGames.isEmpty) {
      nextGameIdx = 0;
      nextMistakeIdx = 0;
    } else if (removedIdx < nextGameIdx) {
      nextGameIdx -= 1;
    } else if (removedIdx == nextGameIdx) {
      nextGameIdx = nextGameIdx.clamp(0, nextGames.length - 1);
      nextMistakeIdx = 0;
    }

    final updated = current.copyWith(
      games: nextGames,
      currentGameIndex: nextGameIdx,
      currentMistakeIndex: nextMistakeIdx,
      updatedAt: DateTime.now(),
    );
    collections = [
      ...collections.sublist(0, idx),
      updated,
      ...collections.sublist(idx + 1),
    ];
    await _persistCollections();
    await _persistCollectedAnalyses();
    _pushCollectionInBackground(updated);
    notifyListeners();
  }

  Future<void> reorderCollectionGames(
    String collectionId,
    int oldIndex,
    int newIndex,
  ) async {
    final idx = collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;
    final current = collections[idx];
    if (oldIndex < 0 ||
        oldIndex >= current.games.length ||
        newIndex < 0 ||
        newIndex > current.games.length) {
      return;
    }

    var targetIndex = newIndex;
    if (oldIndex < targetIndex) {
      targetIndex -= 1;
    }
    if (oldIndex == targetIndex) return;

    final activeGameKey = current.currentGame?.uniqueKey;
    final reordered = List<ChessGameSummary>.from(current.games);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(targetIndex, moved);

    final nextGameIdx = activeGameKey == null
        ? 0
        : reordered.indexWhere((g) => g.uniqueKey == activeGameKey);

    final updated = current.copyWith(
      games: reordered,
      currentGameIndex: nextGameIdx < 0 ? 0 : nextGameIdx,
      updatedAt: DateTime.now(),
    );
    collections = [
      ...collections.sublist(0, idx),
      updated,
      ...collections.sublist(idx + 1),
    ];
    await _persistCollections();
    _pushCollectionInBackground(updated);
    notifyListeners();
  }

  Future<void> renameCollection(String collectionId, String newName) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) return;
    final idx = collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;

    final updated = collections[idx].copyWith(
      name: cleanName,
      updatedAt: DateTime.now(),
    );
    collections = [
      ...collections.sublist(0, idx),
      updated,
      ...collections.sublist(idx + 1),
    ];
    await _persistCollections();
    _pushCollectionInBackground(updated);
    notifyListeners();
  }

  Future<void> deleteCollection(String collectionId) async {
    final next = collections.where((c) => c.id != collectionId).toList();
    if (next.length == collections.length) return;
    final deletedAt = DateTime.now();
    collections = next;
    _deletedCollections[collectionId] = deletedAt;
    await _persistCollections();
    await _storage.saveDeletedCollections(_deletedCollections);
    await _persistCollectedAnalyses();
    _pushCollectionDeletionInBackground(collectionId, deletedAt);
    notifyListeners();
  }

  Future<void> setCollectionProgress(
    String collectionId, {
    required int gameIndex,
    int mistakeIndex = 0,
  }) async {
    final idx = collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;
    final current = collections[idx];
    if (current.games.isEmpty) return;

    final clampedGame = gameIndex.clamp(0, current.games.length - 1);
    final clampedMistake = mistakeIndex.clamp(0, 10000);
    if (current.currentGameIndex == clampedGame &&
        current.currentMistakeIndex == clampedMistake) {
      return;
    }

    final updated = current.copyWith(
      currentGameIndex: clampedGame,
      currentMistakeIndex: clampedMistake,
      updatedAt: DateTime.now(),
    );
    collections = [
      ...collections.sublist(0, idx),
      updated,
      ...collections.sublist(idx + 1),
    ];
    await _persistCollections();
    _pushCollectionInBackground(updated);
    notifyListeners();
  }

  /// Records completion of the error review for [finishedGameIndex] inside
  /// [collectionId]. Advances to the next game, or increments
  /// [GameCollection.completedCycles] and resets to the first game when the
  /// last game in the collection finishes.
  Future<({GameCollection? collection, bool cycleCompleted, int? nextGameIndex})>
  completeCollectionGameReview(
    String collectionId,
    int finishedGameIndex,
  ) async {
    final idx = collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) {
      return (collection: null, cycleCompleted: false, nextGameIndex: null);
    }
    final current = collections[idx];
    if (current.games.isEmpty) {
      return (collection: current, cycleCompleted: false, nextGameIndex: null);
    }

    final isLastGame = finishedGameIndex >= current.games.length - 1;
    final GameCollection updated;
    final int? nextIdx;
    if (isLastGame) {
      updated = current.copyWith(
        currentGameIndex: 0,
        currentMistakeIndex: 0,
        completedCycles: current.completedCycles + 1,
        updatedAt: DateTime.now(),
      );
      nextIdx = null;
    } else {
      nextIdx = (finishedGameIndex + 1).clamp(0, current.games.length - 1);
      updated = current.copyWith(
        currentGameIndex: nextIdx,
        currentMistakeIndex: 0,
        updatedAt: DateTime.now(),
      );
    }

    collections = [
      ...collections.sublist(0, idx),
      updated,
      ...collections.sublist(idx + 1),
    ];
    await _persistCollections();
    _pushCollectionInBackground(updated);
    notifyListeners();
    return (
      collection: updated,
      cycleCompleted: isLastGame,
      nextGameIndex: nextIdx,
    );
  }

  Future<void> resetCollectionCycle(String collectionId) async {
    await setCollectionProgress(collectionId, gameIndex: 0, mistakeIndex: 0);
  }

  /// Evaluates a proposed move during interactive mistake review with Stockfish 19.
  Future<({
    bool accepted,
    bool rejectedDueToForcedMate,
    StockfishScore? proposedScore,
    StockfishScore? forcedMateScore,
    StockfishScore? positionBestScore,
    bool resolvedPositionBestScore,
  })>
  evaluateReviewProposal({
    required AnalyzedMove mistake,
    required String proposedUci,
    StockfishScore? cachedPositionBestScore,
    bool hasCachedPositionBestScore = false,
  }) {
    return _analyzer.evaluateReviewProposal(
      mistake: mistake,
      proposedUci: proposedUci,
      stockfishDepth: analysisConfig.stockfishDepth,
      cachedPositionBestScore: cachedPositionBestScore,
      hasCachedPositionBestScore: hasCachedPositionBestScore,
    );
  }

  /// Analyzes any board position (including off-book variations) with Stockfish 19.
  Future<List<StockfishEngineLine>> analyzePositionWithStockfish(
    String fen, {
    int multiPv = 3,
  }) {
    return _stockfishEngine.analyzePosition(
      fen: fen,
      depth: analysisConfig.stockfishDepth,
      multiPv: multiPv,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _cloudAuthSub?.cancel();
    _cloudAuthErrorSub?.cancel();
    _cloud.dispose();
    _maiaEngine.dispose();
    _stockfishEngine.dispose();
    super.dispose();
  }
}
