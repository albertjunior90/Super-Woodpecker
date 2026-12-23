import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../state/app_controller.dart';
import '../widgets/supabase_auth_form.dart';

/// Modal bottom sheet for cloud sync configuration, account status,
/// and authentication (Email/Password + Google OAuth via Supabase).
class CloudSyncSheet extends StatefulWidget {
  const CloudSyncSheet({super.key, required this.controller});

  final AppController controller;

  @override
  State<CloudSyncSheet> createState() => _CloudSyncSheetState();
}

class _CloudSyncSheetState extends State<CloudSyncSheet> {
  bool _busy = false;
  String? _error;
  String? _info;

  Future<void> _syncNow() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    await widget.controller.syncWithCloud();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (widget.controller.cloudSyncError != null) {
        _error = widget.controller.cloudSyncError;
      } else {
        _info = 'Sincronización completada.';
      }
    });
  }

  Future<void> _signOut() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    await widget.controller.signOutCloud();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final user = ctrl.cloudUser;
        final syncError = _error ?? ctrl.cloudSyncError;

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
                        Icons.cloud_sync_outlined,
                        color: Color(0xFF5CAEFF),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Sincronización en la nube',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Sincroniza tus colecciones, su orden, tu progreso y ciclos completos entre el sitio web y el celular usando tu propio proyecto Supabase.',
                    style: TextStyle(fontSize: 13, color: Colors.white70),
                  ),
                  const SizedBox(height: 14),
                  if (user != null) ...[
                    if (syncError != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          syncError,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_info != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _info!,
                          style: const TextStyle(
                            color: Colors.greenAccent,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.cloud_done,
                                  color: Color(0xFFA7D96C),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    user.email ?? user.id,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                ),
                                Chip(
                                  label: Text(
                                    user.provider == 'google'
                                        ? 'Google'
                                        : 'Correo',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              ctrl.lastSyncedAt != null
                                  ? 'Última sincronización: ${DateFormat('dd/MM/yyyy HH:mm').format(ctrl.lastSyncedAt!.toLocal())}'
                                  : 'Sincronización automática activa',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white70,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${ctrl.collections.length} ${ctrl.collections.length == 1 ? "colección" : "colecciones"} sincronizadas',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF5CAEFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _busy || ctrl.isSyncingCloud ? null : _syncNow,
                      icon: ctrl.isSyncingCloud
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync),
                      label: Text(
                        ctrl.isSyncingCloud
                            ? 'Sincronizando...'
                            : 'Sincronizar ahora',
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _signOut,
                      icon: const Icon(Icons.logout, size: 18),
                      label: const Text('Cerrar sesión'),
                    ),
                  ] else
                    SupabaseAuthForm(controller: ctrl),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
