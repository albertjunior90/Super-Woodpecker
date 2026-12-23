import 'package:flutter/material.dart';

import '../models/chess_game.dart';
import '../screens/auth_screen.dart';
import '../screens/collection_detail_screen.dart';
import '../screens/game_review_screen.dart';
import '../screens/home_screen.dart';
import '../state/app_controller.dart';

class AppRoutes {
  static const home = '/';
  static const auth = '/auth';
  static const collections = '/collections';
  static const collectionDetail = '/collection';
  static const gameReview = '/review';
}

class GameReviewRouteArgs {
  const GameReviewRouteArgs({
    required this.game,
    this.collectionId,
    this.collectionGameIndex,
    this.initialMistakeIndex = 0,
    this.autoStartReview = false,
  });

  final ChessGameSummary game;
  final String? collectionId;
  final int? collectionGameIndex;
  final int initialMistakeIndex;
  final bool autoStartReview;
}

/// Guards a protected route so unauthenticated users are shown [AuthScreen]
/// whenever Supabase Auth is configured.
class ProtectedRouteGate extends StatelessWidget {
  const ProtectedRouteGate({
    super.key,
    required this.controller,
    required this.child,
  });

  final AppController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isInitialized) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (controller.requiresAuthForProtectedRoutes) {
          return AuthScreen(controller: controller);
        }
        return child;
      },
    );
  }
}

/// Central route factory enforcing [ProtectedRouteGate] on all protected paths.
Route<dynamic> buildAppRoute(
  RouteSettings settings,
  AppController controller,
) {
  final name = settings.name ?? AppRoutes.home;
  final uri = Uri.tryParse(name);
  final path = uri?.path ?? name;

  Widget page;
  switch (path) {
    case AppRoutes.auth:
      page = ListenableBuilder(
        listenable: controller,
        builder: (context, _) => controller.canAccessProtectedRoutes
            ? HomeScreen(controller: controller)
            : AuthScreen(controller: controller),
      );
    case AppRoutes.collections:
      page = ProtectedRouteGate(
        controller: controller,
        child: HomeScreen(controller: controller, initialTabIndex: 1),
      );
    case AppRoutes.collectionDetail:
      final collectionId =
          (settings.arguments as String?) ?? uri?.queryParameters['id'] ?? '';
      page = ProtectedRouteGate(
        controller: controller,
        child: CollectionDetailScreen(
          controller: controller,
          collectionId: collectionId,
        ),
      );
    case AppRoutes.gameReview:
      final args = settings.arguments;
      if (args is GameReviewRouteArgs) {
        page = ProtectedRouteGate(
          controller: controller,
          child: GameReviewScreen(
            controller: controller,
            game: args.game,
            collectionId: args.collectionId,
            collectionGameIndex: args.collectionGameIndex,
            initialMistakeIndex: args.initialMistakeIndex,
            autoStartReview: args.autoStartReview,
          ),
        );
      } else {
        page = ProtectedRouteGate(
          controller: controller,
          child: HomeScreen(controller: controller),
        );
      }
    case AppRoutes.home:
    default:
      page = ProtectedRouteGate(
        controller: controller,
        child: HomeScreen(controller: controller),
      );
  }

  return MaterialPageRoute<void>(settings: settings, builder: (_) => page);
}
