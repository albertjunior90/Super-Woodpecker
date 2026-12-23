import 'package:flutter/material.dart';

import '../models/chess_game.dart';
import '../state/app_controller.dart';

/// Modal sheet allowing the user to add [game] to an existing collection
/// or create a new collection for it.
class CollectGameSheet extends StatefulWidget {
  const CollectGameSheet({
    super.key,
    required this.controller,
    required this.game,
  });

  final AppController controller;
  final ChessGameSummary game;

  @override
  State<CollectGameSheet> createState() => _CollectGameSheetState();
}

class _CollectGameSheetState extends State<CollectGameSheet> {
  final _nameCtrl = TextEditingController();
  String? _errorText;
  bool _isSaving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _addToExisting(String collectionId, String name) async {
    if (_isSaving) return;
    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    final added = await widget.controller.addGameToCollection(
      collectionId,
      widget.game,
    );
    if (!mounted) return;
    Navigator.of(context).pop(
      added
          ? 'Partida agregada a "$name".'
          : 'Esta partida ya está en "$name".',
    );
  }

  Future<void> _createAndAdd() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = 'Escribe un nombre para la colección.');
      return;
    }
    if (_isSaving) return;
    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    final created = await widget.controller.createCollection(
      name,
      initialGame: widget.game,
    );
    if (!mounted) return;
    Navigator.of(
      context,
    ).pop('Colección "${created.name}" creada con esta partida.');
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final collections = widget.controller.collections;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.collections_bookmark_outlined,
                    color: Color(0xFF5CAEFF),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Coleccionar partida',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${widget.game.whiteUsername} vs ${widget.game.blackUsername}',
                style: const TextStyle(fontSize: 13, color: Colors.white70),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 16),
              if (collections.isNotEmpty) ...[
                const Text(
                  'Agregar a una colección existente',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: collections.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final col = collections[index];
                      final alreadyIn = col.containsGame(widget.game.uniqueKey);
                      return Material(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(10),
                        child: ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          leading: Icon(
                            alreadyIn
                                ? Icons.bookmark_added
                                : Icons.folder_outlined,
                            color: alreadyIn
                                ? const Color(0xFF7FA650)
                                : const Color(0xFF5CAEFF),
                          ),
                          title: Text(
                            col.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${col.games.length} ${col.games.length == 1 ? "partida" : "partidas"} · ${col.completedCycles} ${col.completedCycles == 1 ? "ciclo" : "ciclos"}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: alreadyIn
                              ? const Text(
                                  'Agregada',
                                  style: TextStyle(
                                    color: Color(0xFF7FA650),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                )
                              : const Icon(Icons.add_circle_outline),
                          onTap: _isSaving || alreadyIn
                              ? null
                              : () => _addToExisting(col.id, col.name),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 18),
                const Divider(),
                const SizedBox(height: 12),
              ],
              Text(
                collections.isEmpty
                    ? 'Crear una nueva colección'
                    : 'O crear una nueva colección',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _createAndAdd(),
                decoration: InputDecoration(
                  hintText: 'Ej. Errores en aperturas, Finales de torre...',
                  border: const OutlineInputBorder(),
                  errorText: _errorText,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _isSaving ? null : _createAndAdd,
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('Crear colección y agregar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
