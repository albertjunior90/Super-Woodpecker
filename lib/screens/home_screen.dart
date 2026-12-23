import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/chess_game.dart';
import '../models/collection_models.dart';
import '../state/app_controller.dart';
import 'accounts_sheet.dart';
import 'analysis_settings_sheet.dart';
import 'cloud_sync_sheet.dart';
import 'collection_detail_screen.dart';
import 'game_review_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.initialTabIndex = 0,
  });

  final AppController controller;
  final int initialTabIndex;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late int _tabIndex;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex.clamp(0, 1);
  }

  void _openAccounts(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => AccountsSheet(controller: widget.controller),
    );
  }

  void _openAnalysisSettings(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => AnalysisSettingsSheet(
        initialConfig: widget.controller.analysisConfig,
        onSave: widget.controller.updateAnalysisConfig,
      ),
    );
  }

  void _openCloudSync(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CloudSyncSheet(controller: widget.controller),
    );
  }

  Future<void> _createEmptyCollection(BuildContext context) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nueva colección'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Ej. Errores en aperturas',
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
            child: const Text('Crear'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name != null && name.trim().isNotEmpty) {
      await widget.controller.createCollection(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final games = controller.visibleGames;
        final cfg = controller.analysisConfig;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Super Woodpecker'),
            actions: [
              TextButton.icon(
                onPressed: () => _openAnalysisSettings(context),
                icon: const Icon(Icons.psychology_outlined),
                label: Text('Maia ${cfg.maiaElo} · ${cfg.coveragePercent.round()}%'),
              ),
              IconButton(
                tooltip: controller.isCloudSignedIn
                    ? 'Nube conectada (${controller.cloudUser?.email ?? ""})'
                    : 'Sincronización en la nube (Supabase)',
                onPressed: () => _openCloudSync(context),
                icon: controller.isSyncingCloud
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        controller.isCloudSignedIn
                            ? Icons.cloud_done
                            : Icons.cloud_off_outlined,
                        color: controller.isCloudSignedIn
                            ? const Color(0xFFA7D96C)
                            : null,
                      ),
              ),
              IconButton(
                tooltip: 'Cuentas (Lichess / Chess.com)',
                onPressed: () => _openAccounts(context),
                icon: const Icon(Icons.manage_accounts_outlined),
              ),
              if (_tabIndex == 0)
                IconButton(
                  tooltip: 'Actualizar partidas',
                  onPressed: controller.isLoadingGames
                      ? null
                      : controller.refreshGames,
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
          body: _tabIndex == 1
              ? _CollectionsTab(
                  controller: controller,
                  onCreateCollection: () => _createEmptyCollection(context),
                  onOpenCloudSync: () => _openCloudSync(context),
                )
              : !controller.hasAnyAccount
              ? _EmptyAccountsView(onConnect: () => _openAccounts(context))
              : Column(
                  children: [
                    _FilterBar(controller: controller),
                    if (controller.partialErrors.isNotEmpty)
                      Container(
                        width: double.infinity,
                        color: Colors.amber.withValues(alpha: 0.16),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Text(
                          controller.partialErrors.join(' | '),
                          style: const TextStyle(
                            color: Colors.amber,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (controller.isLoadingGames)
                      const LinearProgressIndicator(),
                    Expanded(
                      child: controller.loadError != null && games.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(controller.loadError!),
                              ),
                            )
                          : games.isEmpty
                          ? Center(
                              child: Text(
                                controller.isLoadingGames
                                    ? 'Descargando partidas...'
                                    : 'No hay partidas que coincidan con el filtro.',
                                style: const TextStyle(color: Colors.white70),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(12),
                              itemCount: games.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final game = games[index];
                                final cached =
                                    controller.getCachedAnalysis(game);
                                return _GameCard(
                                  game: game,
                                  mistakeCount: cached?.userMistakes.length,
                                  isCollected: controller.isGameInAnyCollection(
                                    game,
                                  ),
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => GameReviewScreen(
                                          controller: controller,
                                          game: game,
                                        ),
                                      ),
                                    );
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.sports_esports_outlined),
                selectedIcon: Icon(Icons.sports_esports),
                label: 'Partidas',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: controller.collections.isNotEmpty,
                  label: Text('${controller.collections.length}'),
                  child: const Icon(Icons.collections_bookmark_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: controller.collections.isNotEmpty,
                  label: Text('${controller.collections.length}'),
                  child: const Icon(Icons.collections_bookmark),
                ),
                label: 'Colecciones',
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EmptyAccountsView extends StatelessWidget {
  const _EmptyAccountsView({required this.onConnect});

  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.extension_outlined,
                    size: 56,
                    color: Color(0xFF5CAEFF),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Conecta Lichess y Chess.com',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Importa tus partidas en orden cronológico, fíltralas por Bullet, Blitz, Rápida o Clásica y revisa tus errores combinando Maia (600–2600) con Stockfish 19.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, height: 1.4),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: onConnect,
                    icon: const Icon(Icons.login),
                    label: const Text('Conectar cuentas'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF201E1A),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('Todas'),
                    selected: controller.selectedCategories.isEmpty,
                    onSelected: (_) => controller.clearCategoryFilter(),
                  ),
                  const SizedBox(width: 6),
                  for (final cat in TimeControlCategory.values) ...[
                    FilterChip(
                      label: Text(cat.label),
                      selected: controller.selectedCategories.contains(cat),
                      onSelected: (_) => controller.toggleCategory(cat),
                    ),
                    const SizedBox(width: 6),
                  ],
                  const VerticalDivider(width: 16),
                  ChoiceChip(
                    label: const Text('Lichess'),
                    selected:
                        controller.selectedPlatform == GamePlatform.lichess,
                    onSelected: (v) => controller.setPlatformFilter(
                      v ? GamePlatform.lichess : null,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Chess.com'),
                    selected:
                        controller.selectedPlatform == GamePlatform.chessCom,
                    onSelected: (v) => controller.setPlatformFilter(
                      v ? GamePlatform.chessCom : null,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: Icon(
                      controller.newestFirst
                          ? Icons.arrow_downward
                          : Icons.arrow_upward,
                      size: 16,
                    ),
                    label: Text(
                      controller.newestFirst ? 'Más recientes' : 'Más antiguas',
                    ),
                    onPressed: controller.toggleSortOrder,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GameCard extends StatelessWidget {
  const _GameCard({
    required this.game,
    required this.onTap,
    this.mistakeCount,
    this.isCollected = false,
  });

  final ChessGameSummary game;
  final int? mistakeCount;
  final bool isCollected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final outcomeColor = switch (game.userOutcome) {
      'W' => const Color(0xFF4CAF50),
      'L' => const Color(0xFFE5534B),
      'D' => const Color(0xFF9E9E9E),
      _ => Colors.white54,
    };
    final outcomeText = switch (game.userOutcome) {
      'W' => 'Victoria',
      'L' => 'Derrota',
      'D' => 'Tablas',
      _ => '*',
    };

    final dateStr = DateFormat('dd/MM/yyyy HH:mm').format(game.playedAt.toLocal());

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 6,
                height: 58,
                decoration: BoxDecoration(
                  color: outcomeColor,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _PlatformBadge(platform: game.platform),
                        const SizedBox(width: 6),
                        Text(
                          '${game.timeControlCategory.label} · ${game.timeControlLabel}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white70,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          dateStr,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white54,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${game.whiteUsername} (${game.whiteElo ?? "?"}) vs ${game.blackUsername} (${game.blackElo ?? "?"})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          'Jugaste con ${game.userSide.labelEs} · $outcomeText',
                          style: TextStyle(fontSize: 12, color: outcomeColor),
                        ),
                        if (game.openingName != null &&
                            game.openingName!.isNotEmpty) ...[
                          const Text(
                            ' · ',
                            style: TextStyle(color: Colors.white38),
                          ),
                          Expanded(
                            child: Text(
                              game.openingName!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white60,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isCollected) ...[
                const Icon(
                  Icons.bookmark_added,
                  size: 18,
                  color: Color(0xFF7FA650),
                ),
                const SizedBox(width: 6),
              ],
              if (mistakeCount != null)
                Chip(
                  label: Text(
                    mistakeCount == 0
                        ? '0 errores'
                        : '$mistakeCount ${mistakeCount == 1 ? "error" : "errores"}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  backgroundColor: mistakeCount == 0
                      ? Colors.green.withValues(alpha: 0.2)
                      : Colors.orange.withValues(alpha: 0.2),
                )
              else
                const Icon(Icons.chevron_right, color: Colors.white54),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlatformBadge extends StatelessWidget {
  const _PlatformBadge({required this.platform});

  final GamePlatform platform;

  @override
  Widget build(BuildContext context) {
    final isLichess = platform == GamePlatform.lichess;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: isLichess
            ? Colors.white.withValues(alpha: 0.14)
            : const Color(0xFF7FA650).withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        platform.label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: isLichess ? Colors.white : const Color(0xFFA7D96C),
        ),
      ),
    );
  }
}

class _CollectionsTab extends StatelessWidget {
  const _CollectionsTab({
    required this.controller,
    required this.onCreateCollection,
    required this.onOpenCloudSync,
  });

  final AppController controller;
  final VoidCallback onCreateCollection;
  final VoidCallback onOpenCloudSync;

  Widget _buildSyncBanner() {
    final signedIn = controller.isCloudSignedIn;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      color: signedIn
          ? const Color(0xFF7FA650).withValues(alpha: 0.14)
          : const Color(0xFF1B78D0).withValues(alpha: 0.14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(
              signedIn ? Icons.cloud_done : Icons.cloud_sync_outlined,
              color: signedIn
                  ? const Color(0xFFA7D96C)
                  : const Color(0xFF5CAEFF),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                signedIn
                    ? 'Sincronizado como ${controller.cloudUser?.email ?? "usuario"}'
                    : 'Inicia sesión con correo o Google para sincronizar tus colecciones entre web y móvil.',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: signedIn && !controller.isSyncingCloud
                  ? controller.syncWithCloud
                  : onOpenCloudSync,
              child: Text(
                signedIn
                    ? (controller.isSyncingCloud ? 'Sincronizando...' : 'Sincronizar')
                    : 'Conectar',
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final collections = controller.collections;

    if (collections.isEmpty) {
      return Column(
        children: [
          _buildSyncBanner(),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.collections_bookmark_outlined,
                            size: 54,
                            color: Color(0xFF5CAEFF),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Sin colecciones todavía',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Entra a cualquier partida y toca "Coleccionar" para armar listas de estudio. Recordaremos el orden, en qué partida te quedaste y cuántas veces completas todas las partidas.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white70, height: 1.4),
                          ),
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            onPressed: onCreateCollection,
                            icon: const Icon(Icons.create_new_folder_outlined),
                            label: const Text('Crear colección'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        _buildSyncBanner(),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Tus colecciones',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              FilledButton.icon(
                onPressed: onCreateCollection,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Nueva'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: collections.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final col = collections[index];
              return _CollectionCard(
                collection: col,
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => CollectionDetailScreen(
                        controller: controller,
                        collectionId: col.id,
                      ),
                    ),
                  );
                },
                onContinue: col.games.isEmpty
                    ? null
                    : () {
                        final idx = col.safeCurrentGameIndex;
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => GameReviewScreen(
                              controller: controller,
                              game: col.games[idx],
                              collectionId: col.id,
                              collectionGameIndex: idx,
                              initialMistakeIndex: col.currentMistakeIndex,
                              autoStartReview: true,
                            ),
                          ),
                        );
                      },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({
    required this.collection,
    required this.onTap,
    this.onContinue,
  });

  final GameCollection collection;
  final VoidCallback onTap;
  final VoidCallback? onContinue;

  @override
  Widget build(BuildContext context) {
    final total = collection.games.length;
    final currentPos = collection.safeCurrentGameIndex + 1;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFF1B78D0).withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.collections_bookmark,
                  color: Color(0xFF5CAEFF),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      collection.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      total == 0
                          ? '0 partidas'
                          : '$total ${total == 1 ? "partida" : "partidas"} · Te quedaste en la $currentPosª de $total',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Colors.white70,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Ciclos completados: ${collection.completedCycles}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFA7D96C),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (onContinue != null) ...[
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: onContinue,
                  child: const Text('Continuar'),
                ),
              ] else
                const Icon(Icons.chevron_right, color: Colors.white54),
            ],
          ),
        ),
      ),
    );
  }
}
