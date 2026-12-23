import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/chess_game.dart';
import '../models/collection_models.dart';
import '../state/app_controller.dart';
import 'game_review_screen.dart';

/// Displays an ordered collection of games, remembers where the user left off,
/// and tracks how many full error-review cycles have been completed.
class CollectionDetailScreen extends StatelessWidget {
  const CollectionDetailScreen({
    super.key,
    required this.controller,
    required this.collectionId,
  });

  final AppController controller;
  final String collectionId;

  Future<void> _renameCollection(
    BuildContext context,
    GameCollection collection,
  ) async {
    final ctrl = TextEditingController(text: collection.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renombrar colección'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nombre',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nextName != null && nextName.trim().isNotEmpty) {
      await controller.renameCollection(collection.id, nextName);
    }
  }

  Future<void> _deleteCollection(
    BuildContext context,
    GameCollection collection,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar colección'),
        content: Text(
          '¿Seguro que quieres eliminar "${collection.name}"? Las partidas originales en Lichess/Chess.com no se ven afectadas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteCollection(collection.id);
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  void _openGame(
    BuildContext context,
    GameCollection collection,
    int index, {
    required bool autoStartReview,
  }) {
    final game = collection.games[index];
    final initialMistake = index == collection.safeCurrentGameIndex
        ? collection.currentMistakeIndex
        : 0;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GameReviewScreen(
          controller: controller,
          game: game,
          collectionId: collection.id,
          collectionGameIndex: index,
          initialMistakeIndex: initialMistake,
          autoStartReview: autoStartReview,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final collection = controller.getCollectionById(collectionId);
        if (collection == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Colección')),
            body: const Center(child: Text('Colección no encontrada.')),
          );
        }

        final games = collection.games;
        final currentIdx = collection.safeCurrentGameIndex;
        final currentGame = collection.currentGame;
        final hasSavedProgress =
            games.isNotEmpty &&
            (currentIdx > 0 || collection.currentMistakeIndex > 0);

        return Scaffold(
          appBar: AppBar(
            title: Text(collection.name, overflow: TextOverflow.ellipsis),
            actions: [
              PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == 'rename') {
                    _renameCollection(context, collection);
                  } else if (value == 'delete') {
                    _deleteCollection(context, collection);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Renombrar')),
                  PopupMenuItem(value: 'delete', child: Text('Eliminar')),
                ],
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${games.length} ${games.length == 1 ? "partida" : "partidas"} en orden',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                if (currentGame != null)
                                  Text(
                                    'Te quedaste en la partida ${currentIdx + 1} de ${games.length}: ${currentGame.whiteUsername} vs ${currentGame.blackUsername}${collection.currentMistakeIndex > 0 ? " (error ${collection.currentMistakeIndex + 1})" : ""}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF5CAEFF),
                                    ),
                                  )
                                else
                                  const Text(
                                    'Entra a cualquier partida y pulsa "Coleccionar" para agregarla aquí.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.white70,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF7FA650,
                              ).withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(
                                  0xFF7FA650,
                                ).withValues(alpha: 0.45),
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  '${collection.completedCycles}',
                                  key: const ValueKey('collection-cycles-count'),
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFFA7D96C),
                                  ),
                                ),
                                const Text(
                                  'Ciclos\ncompletos',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white70,
                                    height: 1.15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (games.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: () => _openGame(
                            context,
                            collection,
                            currentIdx,
                            autoStartReview: true,
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF1B78D0),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          icon: const Icon(Icons.play_arrow),
                          label: Text(
                            hasSavedProgress
                                ? 'CONTINUAR REVISIÓN (PARTIDA ${currentIdx + 1} DE ${games.length})'
                                : 'INICIAR REVISIÓN (PARTIDA 1 DE ${games.length})',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (hasSavedProgress) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () =>
                                controller.resetCollectionCycle(collection.id),
                            icon: const Icon(Icons.restart_alt, size: 18),
                            label: const Text('Volver a la 1ª partida'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (games.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No hay partidas en esta colección todavía.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                )
              else
                for (var i = 0; i < games.length; i++)
                  _CollectionGameTile(
                    index: i,
                    total: games.length,
                    game: games[i],
                    isCurrent: i == currentIdx,
                    isCompletedInCycle: i < currentIdx,
                    mistakeCount: controller
                        .getCachedAnalysis(games[i])
                        ?.userMistakes
                        .length,
                    onTap: () => _openGame(
                      context,
                      collection,
                      i,
                      autoStartReview: false,
                    ),
                    onMoveUp: i > 0
                        ? () => controller.reorderCollectionGames(
                            collection.id,
                            i,
                            i - 1,
                          )
                        : null,
                    onMoveDown: i + 1 < games.length
                        ? () => controller.reorderCollectionGames(
                            collection.id,
                            i,
                            i + 2,
                          )
                        : null,
                    onRemove: () => controller.removeGameFromCollection(
                      collection.id,
                      games[i].uniqueKey,
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _CollectionGameTile extends StatelessWidget {
  const _CollectionGameTile({
    required this.index,
    required this.total,
    required this.game,
    required this.isCurrent,
    required this.isCompletedInCycle,
    required this.mistakeCount,
    required this.onTap,
    required this.onRemove,
    this.onMoveUp,
    this.onMoveDown,
  });

  final int index;
  final int total;
  final ChessGameSummary game;
  final bool isCurrent;
  final bool isCompletedInCycle;
  final int? mistakeCount;
  final VoidCallback onTap;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final dateStr = DateFormat('dd/MM/yyyy').format(game.playedAt.toLocal());

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isCurrent
            ? const BorderSide(color: Color(0xFF5CAEFF), width: 1.4)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: isCurrent
                    ? const Color(0xFF1B78D0)
                    : isCompletedInCycle
                    ? const Color(0xFF7FA650)
                    : Colors.white12,
                child: isCompletedInCycle
                    ? const Icon(Icons.check, size: 16, color: Colors.white)
                    : Text(
                        '${index + 1}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${game.whiteUsername} vs ${game.blackUsername}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isCurrent)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF1B78D0,
                              ).withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Actual',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF5CAEFF),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${game.platform.label} · ${game.timeControlCategory.label} · $dateStr'
                      '${mistakeCount != null ? " · $mistakeCount ${mistakeCount == 1 ? "error" : "errores"}" : ""}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white70,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Subir',
                onPressed: onMoveUp,
                icon: const Icon(Icons.arrow_upward, size: 18),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: 'Bajar',
                onPressed: onMoveDown,
                icon: const Icon(Icons.arrow_downward, size: 18),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: 'Quitar de la colección',
                onPressed: onRemove,
                icon: const Icon(
                  Icons.delete_outline,
                  size: 19,
                  color: Colors.white60,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
