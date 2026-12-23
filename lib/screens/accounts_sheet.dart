import 'dart:async';

import 'package:flutter/material.dart';

import '../state/app_controller.dart';

class AccountsSheet extends StatefulWidget {
  const AccountsSheet({super.key, required this.controller});

  final AppController controller;

  @override
  State<AccountsSheet> createState() => _AccountsSheetState();
}

class _AccountsSheetState extends State<AccountsSheet> {
  final _lichessUserCtrl = TextEditingController();
  final _lichessTokenCtrl = TextEditingController();
  final _chessComUserCtrl = TextEditingController();

  bool _busyLichess = false;
  bool _busyChessCom = false;
  bool _showManualLichess = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lichessUserCtrl.text =
        widget.controller.rememberedLichessUsername ??
        widget.controller.lichessAccount?.username ??
        '';
    _chessComUserCtrl.text =
        widget.controller.rememberedChessComUsername ??
        widget.controller.chessComAccount?.username ??
        '';
    // Remember usernames as they are typed, even without connecting.
    _lichessUserCtrl.addListener(_onLichessUsernameChanged);
    _chessComUserCtrl.addListener(_onChessComUsernameChanged);
  }

  void _onLichessUsernameChanged() {
    unawaited(widget.controller.rememberLichessUsername(_lichessUserCtrl.text));
  }

  void _onChessComUsernameChanged() {
    unawaited(
      widget.controller.rememberChessComUsername(_chessComUserCtrl.text),
    );
  }

  @override
  void dispose() {
    _lichessUserCtrl.removeListener(_onLichessUsernameChanged);
    _chessComUserCtrl.removeListener(_onChessComUsernameChanged);
    _lichessUserCtrl.dispose();
    _lichessTokenCtrl.dispose();
    _chessComUserCtrl.dispose();
    super.dispose();
  }

  Future<void> _loginLichessOAuth() async {
    setState(() {
      _busyLichess = true;
      _error = null;
    });
    try {
      await widget.controller.connectLichessOAuth();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busyLichess = false);
    }
  }

  Future<void> _connectLichessManual() async {
    setState(() {
      _busyLichess = true;
      _error = null;
    });
    try {
      await widget.controller.connectLichessManual(
        username: _lichessUserCtrl.text,
        personalToken: _lichessTokenCtrl.text,
      );
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busyLichess = false);
    }
  }

  Future<void> _connectChessCom() async {
    setState(() {
      _busyChessCom = true;
      _error = null;
    });
    try {
      await widget.controller.connectChessCom(_chessComUserCtrl.text);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busyChessCom = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lichess = widget.controller.lichessAccount;
    final chessCom = widget.controller.chessComAccount;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Conectar cuentas',
                      style: TextStyle(
                        fontSize: 20,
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
              if (_error != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.redAccent),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              // Lichess Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.verified_user_outlined),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Lichess',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (lichess != null)
                            Chip(
                              label: Text(
                                lichess.isOAuthAuthenticated
                                    ? '@${lichess.username} (OAuth)'
                                    : '@${lichess.username}',
                              ),
                              backgroundColor: Colors.green.withValues(
                                alpha: 0.2,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (lichess != null) ...[
                        OutlinedButton.icon(
                          onPressed: _busyLichess
                              ? null
                              : () async {
                                  await widget.controller.disconnectLichess();
                                  if (mounted) setState(() {});
                                },
                          icon: const Icon(Icons.logout),
                          label: const Text('Desconectar Lichess'),
                        ),
                      ] else ...[
                        FilledButton.icon(
                          onPressed: _busyLichess ? null : _loginLichessOAuth,
                          icon: _busyLichess
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.login),
                          label: const Text(
                            'Iniciar sesión con Lichess (OAuth)',
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(
                              () => _showManualLichess = !_showManualLichess,
                            );
                          },
                          child: Text(
                            _showManualLichess
                                ? 'Ocultar conexión manual'
                                : 'O conectar con usuario / token personal',
                          ),
                        ),
                        if (_showManualLichess) ...[
                          TextField(
                            controller: _lichessUserCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Usuario de Lichess',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _lichessTokenCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Token personal (opcional)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton(
                            onPressed: _busyLichess
                                ? null
                                : _connectLichessManual,
                            child: const Text('Conectar Lichess'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Chess.com Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.public),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Chess.com',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (chessCom != null)
                            Chip(
                              label: Text('@${chessCom.username}'),
                              backgroundColor: Colors.green.withValues(
                                alpha: 0.2,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Chess.com expone tu historial mediante su API pública oficial usando tu nombre de usuario.',
                        style: TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                      const SizedBox(height: 12),
                      if (chessCom != null)
                        OutlinedButton.icon(
                          onPressed: _busyChessCom
                              ? null
                              : () async {
                                  await widget.controller.disconnectChessCom();
                                  if (mounted) setState(() {});
                                },
                          icon: const Icon(Icons.logout),
                          label: const Text('Desconectar Chess.com'),
                        )
                      else ...[
                        TextField(
                          controller: _chessComUserCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Usuario de Chess.com',
                            border: OutlineInputBorder(),
                          ),
                          onSubmitted: (_) => _connectChessCom(),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: _busyChessCom ? null : _connectChessCom,
                          icon: _busyChessCom
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.link),
                          label: const Text('Conectar Chess.com'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
