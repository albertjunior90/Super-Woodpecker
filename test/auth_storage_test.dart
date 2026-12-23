import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_woodpecker/models/analysis_models.dart';
import 'package:super_woodpecker/models/chess_game.dart';
import 'package:super_woodpecker/screens/accounts_sheet.dart';
import 'package:super_woodpecker/services/auth_storage.dart';
import 'package:super_woodpecker/state/app_controller.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('default analysis config is Maia 2200, 70% coverage, depth 14 when none is saved', () async {
    const defaultConfig = AnalysisConfig();
    expect(defaultConfig.maiaElo, 2200);
    expect(defaultConfig.coveragePercent, 70.0);
    expect(defaultConfig.stockfishDepth, 14);

    final loadedDefault = await AuthStorage().loadAnalysisConfig();
    expect(loadedDefault.maiaElo, 2200);
    expect(loadedDefault.coveragePercent, 70.0);
    expect(loadedDefault.stockfishDepth, 14);

    // A previously saved setting still takes precedence over the default.
    await AuthStorage().saveAnalysisConfig(
      const AnalysisConfig(
        maiaElo: 1800,
        coveragePercent: 85,
        stockfishDepth: 16,
      ),
    );
    final loadedSaved = await AuthStorage().loadAnalysisConfig();
    expect(loadedSaved.maiaElo, 1800);
    expect(loadedSaved.coveragePercent, 85.0);
    expect(loadedSaved.stockfishDepth, 16);
  });

  test('remembered usernames are saved and survive a new instance', () async {
    final storage = AuthStorage();
    await storage.saveRememberedLichessUsername('  MiLichess ');
    await storage.saveRememberedChessComUsername('MiChessCom');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('remembered_lichess_username'), 'MiLichess');
    expect(prefs.getString('remembered_chesscom_username'), 'MiChessCom');

    // A fresh instance (simulating an app restart) reads them back.
    final reopened = AuthStorage();
    expect(await reopened.loadRememberedLichessUsername(), 'MiLichess');
    expect(await reopened.loadRememberedChessComUsername(), 'MiChessCom');
  });

  test('connecting also remembers, disconnecting keeps the username', () async {
    final storage = AuthStorage();

    await storage.saveLichessAccount(
      const ConnectedAccount(
        platform: GamePlatform.lichess,
        username: 'pepe_lichess',
        accessToken: 'tok',
        isOAuthAuthenticated: true,
      ),
    );
    await storage.saveChessComAccount(
      const ConnectedAccount(
        platform: GamePlatform.chessCom,
        username: 'pepe_chess',
      ),
    );
    expect(await storage.loadRememberedLichessUsername(), 'pepe_lichess');
    expect(await storage.loadRememberedChessComUsername(), 'pepe_chess');

    await storage.clearLichessAccount();
    await storage.clearChessComAccount();
    expect(await storage.loadLichessAccount(), isNull);
    expect(await storage.loadChessComAccount(), isNull);
    // Usernames stay remembered for the next login.
    expect(await storage.loadRememberedLichessUsername(), 'pepe_lichess');
    expect(await storage.loadRememberedChessComUsername(), 'pepe_chess');
  });

  test('remembered username falls back to legacy connected username', () async {
    SharedPreferences.setMockInitialValues({
      'lichess_username': 'legacy_lichess',
      'chesscom_username': 'legacy_chess',
    });

    final storage = AuthStorage();
    expect(await storage.loadRememberedLichessUsername(), 'legacy_lichess');
    expect(await storage.loadRememberedChessComUsername(), 'legacy_chess');
  });

  test('empty remembered username clears it', () async {
    final storage = AuthStorage();
    await storage.saveRememberedChessComUsername('alguien');
    await storage.saveRememberedChessComUsername('   ');

    expect(await storage.loadRememberedChessComUsername(), isNull);
  });

  testWidgets('typing usernames remembers them and prefills next time', (
    tester,
  ) async {
    final controller = AppController();
    addTearDown(controller.dispose);
    await controller.init();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AccountsSheet(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Usuario de Chess.com'),
      'mi_usuario_chess',
    );
    await tester.tap(find.text('O conectar con usuario / token personal'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Usuario de Lichess'),
      'mi_usuario_lichess',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('remembered_chesscom_username'), 'mi_usuario_chess');
    expect(
      prefs.getString('remembered_lichess_username'),
      'mi_usuario_lichess',
    );

    // Reopening the sheet (new State) prefills both fields.
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: AccountsSheet(key: UniqueKey(), controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('O conectar con usuario / token personal'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, 'mi_usuario_chess'), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'mi_usuario_lichess'),
      findsOneWidget,
    );
  });
}
