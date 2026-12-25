import 'dart:async';

import 'package:chess/chess.dart' as ch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_woodpecker/engines/maia3_engine.dart';
import 'package:super_woodpecker/engines/stockfish_engine.dart';
import 'package:super_woodpecker/main.dart';
import 'package:super_woodpecker/models/analysis_models.dart';
import 'package:super_woodpecker/models/chess_game.dart';
import 'package:super_woodpecker/models/collection_models.dart';
import 'package:super_woodpecker/routing/app_routes.dart';
import 'package:super_woodpecker/screens/auth_screen.dart';
import 'package:super_woodpecker/screens/home_screen.dart';
import 'package:super_woodpecker/services/cloud_sync_service.dart';
import 'package:super_woodpecker/state/app_controller.dart';

class _InMemoryCloudBackend {
  final Map<String, RemoteCollectionRecord> collections = {};
  final Map<String, GameAnalysisResult> analyses = {};
  AnalysisConfig? analysisConfig;
  String? lichessUsername;
  String? chessComUsername;
  final Map<String, String> usersByEmail = {};
}

class _FakeCloudSyncService implements CloudSyncService {
  _FakeCloudSyncService(this.backend);

  final _InMemoryCloudBackend backend;
  final _authController = StreamController<CloudUser?>.broadcast();
  final _authErrorController = StreamController<String>.broadcast();

  bool _configured = false;
  String? _url;
  CloudUser? _user;
  int googleSignInCalls = 0;
  String? lastPasswordResetEmail;

  @override
  bool get isConfigured => _configured;

  @override
  bool get hasCompileTimeConfig => false;

  @override
  String? get activeUrl => _url;

  @override
  CloudUser? get currentUser => _user;

  @override
  Stream<CloudUser?> get onAuthStateChanged => _authController.stream;

  @override
  Stream<String> get onAuthError => _authErrorController.stream;

  void emitAuthError(String message) => _authErrorController.add(message);

  @override
  Future<void> initialize({String? url, String? anonKey}) async {
    if (url != null &&
        url.trim().isNotEmpty &&
        anonKey != null &&
        anonKey.trim().isNotEmpty) {
      _configured = true;
      _url = url.trim();
    }
  }

  @override
  Future<CloudUser> signInWithEmail(String email, String password) async {
    final clean = email.trim();
    final saved = backend.usersByEmail[clean];
    if (saved != null && saved != password) {
      throw const CloudAuthException('Invalid login credentials');
    }
    backend.usersByEmail[clean] = password;
    _user = CloudUser(id: 'user-1', email: clean, provider: 'email');
    _authController.add(_user);
    return _user!;
  }

  @override
  Future<({CloudUser? user, bool needsEmailConfirmation})> signUpWithEmail(
    String email,
    String password,
  ) async {
    final clean = email.trim();
    backend.usersByEmail[clean] = password;
    _user = CloudUser(id: 'user-1', email: clean, provider: 'email');
    _authController.add(_user);
    return (user: _user, needsEmailConfirmation: false);
  }

  @override
  Future<void> signInWithGoogle() async {
    googleSignInCalls++;
    _user = const CloudUser(
      id: 'user-1',
      email: 'albert@gmail.com',
      provider: 'google',
    );
    _authController.add(_user);
  }

  @override
  Future<void> resetPasswordForEmail(String email) async {
    lastPasswordResetEmail = email.trim();
  }

  @override
  Future<void> signOut() async {
    _user = null;
    _authController.add(null);
  }

  @override
  Future<CloudSyncPayload> fetchUserData() async {
    return CloudSyncPayload(
      collections: backend.collections.values.toList(growable: false),
      analyses: Map<String, GameAnalysisResult>.from(backend.analyses),
      analysisConfig: backend.analysisConfig,
      lichessUsername: backend.lichessUsername,
      chessComUsername: backend.chessComUsername,
    );
  }

  @override
  Future<void> upsertCollection(GameCollection collection) async {
    backend.collections[collection.id] = RemoteCollectionRecord(
      collection: collection,
    );
  }

  @override
  Future<void> softDeleteCollection(
    String collectionId,
    DateTime deletedAt,
  ) async {
    final existing = backend.collections[collectionId];
    final emptyCol =
        existing?.collection ??
        GameCollection(
          id: collectionId,
          name: '',
          games: const [],
          createdAt: deletedAt,
          updatedAt: deletedAt,
        );
    backend.collections[collectionId] = RemoteCollectionRecord(
      collection: emptyCol,
      deletedAt: deletedAt,
    );
  }

  @override
  Future<void> upsertCollectedAnalysis(
    String cacheKey,
    GameAnalysisResult result,
  ) async {
    backend.analyses[cacheKey] = result;
  }

  @override
  Future<void> upsertUserProfile({
    AnalysisConfig? analysisConfig,
    String? lichessUsername,
    String? chessComUsername,
  }) async {
    if (analysisConfig != null) backend.analysisConfig = analysisConfig;
    if (lichessUsername != null) backend.lichessUsername = lichessUsername;
    if (chessComUsername != null) backend.chessComUsername = chessComUsername;
  }

  @override
  void dispose() {
    _authController.close();
    _authErrorController.close();
  }
}

class _StubMaia extends Maia3Engine {
  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<Maia3Evaluation> evaluate(
    String fen, {
    required int eloSelf,
    int? eloOppo,
  }) async {
    if (fen == ch.Chess.DEFAULT_POSITION) {
      return const Maia3Evaluation(
        moveProbabilities: {'e2e4': 0.9, 'd2d4': 0.1},
        winProbability: 0.5,
      );
    }
    return const Maia3Evaluation(
      moveProbabilities: {'g1f3': 0.8, 'd1h5': 0.05},
      winProbability: 0.5,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _StubStockfish implements StockfishEngine {
  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<Map<String, StockfishScore>> evaluateMoves({
    required String fen,
    required List<String> searchMoves,
    required int depth,
  }) async {
    return {
      for (final m in searchMoves)
        m: m == 'd1h5'
            ? const StockfishScore(cp: -90)
            : const StockfishScore(cp: 40),
    };
  }

  @override
  Future<({String? bestMoveUci, StockfishScore? score})> evaluateBestMove({
    required String fen,
    required int depth,
  }) async => (bestMoveUci: 'g1f3', score: const StockfishScore(cp: 40));

  @override
  Future<List<StockfishEngineLine>> analyzePosition({
    required String fen,
    required int depth,
    int multiPv = 3,
  }) async => const [];

  @override
  Future<void> dispose() async {}
}

ChessGameSummary _sampleGame(String id) => ChessGameSummary(
  id: id,
  platform: GamePlatform.lichess,
  url: 'https://lichess.org/$id',
  whiteUsername: 'hero_$id',
  blackUsername: 'villain_$id',
  whiteElo: 1800,
  blackElo: 1800,
  userSide: ChessSide.white,
  result: '1-0',
  playedAt: DateTime(2026, 2, 1),
  timeControlLabel: '5+0',
  timeControlCategory: TimeControlCategory.blitz,
  pgn: '1. e4 e5 2. Qh5 Nc6 *',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'syncs identical collections, resume position, cycles, and analyses from mobile to web',
    () async {
      final backend = _InMemoryCloudBackend();
      final g1 = _sampleGame('g1');
      final g2 = _sampleGame('g2');
      final g3 = _sampleGame('g3');

      // Device A (Mobile) creates collection, analyzes g3, advances to 3rd game, completes 1 cycle.
      final mobileCloud = _FakeCloudSyncService(backend);
      final mobileCtrl = AppController(
        maiaEngine: _StubMaia(),
        stockfishEngine: _StubStockfish(),
        cloudSyncService: mobileCloud,
      );
      await mobileCtrl.init();
      await mobileCtrl.configureSupabase(
        url: 'https://demo.supabase.co',
        anonKey: 'anon-key',
      );
      await mobileCtrl.signInWithEmail('player@test.com', 'secret123');

      final col = await mobileCtrl.createCollection(
        'Aperturas',
        initialGame: g1,
      );
      await mobileCtrl.addGameToCollection(col.id, g2);
      await mobileCtrl.addGameToCollection(col.id, g3);
      await mobileCtrl.analyzeGame(g3);
      await mobileCtrl.completeCollectionGameReview(col.id, 2); // cycles = 1
      await mobileCtrl.setCollectionProgress(
        col.id,
        gameIndex: 1,
        mistakeIndex: 2,
      );

      // Give background microtasks a tick to push to the fake backend.
      await Future<void>.delayed(Duration.zero);
      expect(mobileCtrl.cloudSyncError, isNull);
      expect(backend.analyses, isNotEmpty);

      // Simulate Device B (Web) with clean local storage signing into the same account.
      SharedPreferences.setMockInitialValues({});
      final webCloud = _FakeCloudSyncService(backend);
      final webCtrl = AppController(
        maiaEngine: _StubMaia(),
        stockfishEngine: _StubStockfish(),
        cloudSyncService: webCloud,
      );
      await webCtrl.init();
      await webCtrl.configureSupabase(
        url: 'https://demo.supabase.co',
        anonKey: 'anon-key',
      );
      await webCtrl.signInWithEmail('player@test.com', 'secret123');

      final syncedCol = webCtrl.getCollectionById(col.id)!;
      expect(syncedCol.name, 'Aperturas');
      expect(syncedCol.games.map((g) => g.id).toList(), ['g1', 'g2', 'g3']);
      expect(syncedCol.currentGameIndex, 1);
      expect(syncedCol.currentMistakeIndex, 2);
      expect(syncedCol.completedCycles, 1);
      expect(webCtrl.cloudSyncError, isNull);
      expect(webCtrl.lastSyncedAt, isNotNull);
      expect(webCtrl.analysisConfig.maiaElo, 2200);
      expect(webCtrl.analysisConfig.coveragePercent, 70.0);
      expect(webCtrl.analysisConfig.stockfishDepth, 14);
      expect(backend.analyses.values.single.gameId, g3.uniqueKey);
      expect(
        backend.analyses.keys.toList(),
        ['${g3.uniqueKey}|2200|70.0|14'],
      );
      expect(webCtrl.getCachedAnalysis(g3), isNotNull);

      // Soft-delete from Web propagates to Mobile on next sync.
      await webCtrl.deleteCollection(col.id);
      await Future<void>.delayed(Duration.zero);

      await mobileCtrl.syncWithCloud();
      expect(mobileCtrl.collections, isEmpty);

      mobileCtrl.dispose();
      webCtrl.dispose();
    },
  );

  testWidgets(
    'CloudSyncSheet supports Supabase config, Email/Password sign in, and Google Auth',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final backend = _InMemoryCloudBackend();
      final g1 = _sampleGame('g1');
      final remoteCol = GameCollection(
        id: 'col_remote',
        name: 'Colección en la nube',
        games: [g1],
        currentGameIndex: 0,
        completedCycles: 4,
        createdAt: DateTime(2026, 2, 1),
        updatedAt: DateTime(2026, 2, 2),
      );
      backend.collections[remoteCol.id] = RemoteCollectionRecord(
        collection: remoteCol,
      );

      final fakeCloud = _FakeCloudSyncService(backend);
      final controller = AppController(
        maiaEngine: _StubMaia(),
        stockfishEngine: _StubStockfish(),
        cloudSyncService: fakeCloud,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      // Open Collections tab and tap Conectar.
      await tester.tap(find.text('Colecciones'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Conectar'));
      await tester.pumpAndSettle();

      // 1) Configure Supabase project URL & Anon Key.
      expect(find.text('Sincronización en la nube'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Supabase Project URL'),
        'https://demo.supabase.co',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Supabase Anon / Publishable Key'),
        'anon-key-123',
      );
      await tester.tap(find.text('Conectar Supabase'));
      await tester.pumpAndSettle();

      // 2) Email + Password sign in is available and works.
      expect(find.text('Continuar con Google'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Correo electrónico'),
        'correo@ejemplo.com',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Contraseña'),
        '123456',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Iniciar sesión'));
      await tester.pumpAndSettle();

      expect(controller.isCloudSignedIn, isTrue);
      expect(controller.cloudUser?.email, 'correo@ejemplo.com');
      expect(find.text('Colección en la nube'), findsOneWidget);
      expect(find.text('Ciclos completados: 4'), findsOneWidget);

      // 3) Sign out (closes sheet) and reopen Conectar to test Google Auth button.
      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
      expect(controller.isCloudSignedIn, isFalse);

      await tester.tap(find.text('Conectar'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continuar con Google'));
      await tester.pumpAndSettle();

      expect(fakeCloud.googleSignInCalls, 1);
      expect(controller.isCloudSignedIn, isTrue);
      expect(controller.cloudUser?.provider, 'google');
      expect(controller.cloudUser?.email, 'albert@gmail.com');

      controller.dispose();
    },
  );

  testWidgets(
    'protected routes redirect unauthenticated users to AuthScreen and unlock after login',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final backend = _InMemoryCloudBackend();
      final g1 = _sampleGame('g1');
      backend.collections['col_1'] = RemoteCollectionRecord(
        collection: GameCollection(
          id: 'col_1',
          name: 'Ruta protegida',
          games: [g1],
          completedCycles: 2,
          createdAt: DateTime(2026, 2, 1),
          updatedAt: DateTime(2026, 2, 2),
        ),
      );

      final fakeCloud = _FakeCloudSyncService(backend);
      final controller = AppController(
        maiaEngine: _StubMaia(),
        stockfishEngine: _StubStockfish(),
        cloudSyncService: fakeCloud,
      );
      await controller.init();
      await controller.configureSupabase(
        url: 'https://demo.supabase.co',
        anonKey: 'anon-key',
      );

      // Try opening the protected '/collections' route directly without session.
      await tester.pumpWidget(
        SuperWoodpeckerApp(
          controller: controller,
          initialRoute: AppRoutes.collections,
        ),
      );
      await tester.pumpAndSettle();

      // Must be gated behind AuthScreen.
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
      expect(find.text('Continuar con Google'), findsOneWidget);

      // Test forgot password flow from AuthScreen.
      await tester.enterText(
        find.widgetWithText(TextField, 'Correo electrónico'),
        'user@chess.com',
      );
      await tester.tap(find.text('¿Olvidaste tu contraseña?'));
      await tester.pumpAndSettle();
      expect(fakeCloud.lastPasswordResetEmail, 'user@chess.com');
      expect(
        find.textContaining('Te enviamos un correo para restablecer tu contraseña'),
        findsOneWidget,
      );

      // Sign in with Email/Password -> automatically unlocks protected '/collections' route.
      await tester.enterText(
        find.widgetWithText(TextField, 'Contraseña'),
        'secret123',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Iniciar sesión'));
      await tester.pumpAndSettle();

      expect(find.byType(AuthScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Ruta protegida'), findsOneWidget);
      expect(find.text('Ciclos completados: 2'), findsOneWidget);

      // Signing out re-engages the protected route gate immediately.
      await controller.signOutCloud();
      await tester.pumpAndSettle();

      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);

      controller.dispose();
    },
  );

  testWidgets(
    'AuthScreen surfaces OAuth callback errors from onAuthError stream',
    (tester) async {
      final backend = _InMemoryCloudBackend();
      final fakeCloud = _FakeCloudSyncService(backend);
      final controller = AppController(
        maiaEngine: _StubMaia(),
        stockfishEngine: _StubStockfish(),
        cloudSyncService: fakeCloud,
      );
      await controller.init();
      await controller.configureSupabase(
        url: 'https://demo.supabase.co',
        anonKey: 'anon-key',
      );

      await tester.pumpWidget(SuperWoodpeckerApp(controller: controller));
      await tester.pumpAndSettle();

      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.text('Invalid API key'), findsNothing);

      fakeCloud.emitAuthError('Invalid API key');
      await tester.pumpAndSettle();

      expect(find.text('Invalid API key'), findsOneWidget);

      await controller.signInWithEmail('user@chess.com', 'secret123');
      await tester.pumpAndSettle();

      expect(controller.cloudSyncError, isNull);
      expect(find.byType(HomeScreen), findsOneWidget);

      controller.dispose();
    },
  );
}
