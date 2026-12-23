import 'package:flutter/material.dart';

import '../state/app_controller.dart';

/// Reusable Supabase project configuration + Email/Password + Google OAuth form.
///
/// Used both in the full-screen [AuthScreen] (protected route gate) and in the
/// [CloudSyncSheet] modal.
class SupabaseAuthForm extends StatefulWidget {
  const SupabaseAuthForm({
    super.key,
    required this.controller,
    this.onAuthenticated,
  });

  final AppController controller;
  final VoidCallback? onAuthenticated;

  @override
  State<SupabaseAuthForm> createState() => _SupabaseAuthFormState();
}

class _SupabaseAuthFormState extends State<SupabaseAuthForm> {
  final _urlCtrl = TextEditingController();
  final _anonKeyCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _isSignUp = false;
  bool _busy = false;
  bool _showProjectConfig = false;
  String? _error;
  String? _info;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = widget.controller.cloudProjectUrl ?? '';
    _showProjectConfig = !widget.controller.isCloudConfigured;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _anonKeyCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSupabaseProject() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await widget.controller.configureSupabase(
        url: _urlCtrl.text,
        anonKey: _anonKeyCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _showProjectConfig = false;
        _info = 'Proyecto Supabase conectado. Ahora inicia sesión.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitEmailAuth() async {
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Ingresa un correo electrónico válido.');
      return;
    }
    if (password.length < 6) {
      setState(
        () => _error = 'La contraseña debe tener al menos 6 caracteres.',
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      if (_isSignUp) {
        final needsConfirm = await widget.controller.signUpWithEmail(
          email,
          password,
        );
        if (!mounted) return;
        if (needsConfirm) {
          setState(() {
            _info =
                'Te enviamos un enlace de confirmación a $email. Confírmalo y luego inicia sesión.';
          });
        } else {
          setState(() => _info = 'Cuenta creada y sincronizada.');
          widget.onAuthenticated?.call();
        }
      } else {
        await widget.controller.signInWithEmail(email, password);
        if (!mounted) return;
        setState(() => _info = 'Sesión iniciada y colecciones sincronizadas.');
        widget.onAuthenticated?.call();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(
        () => _error =
            'Escribe tu correo arriba para enviarte el enlace de recuperación.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await widget.controller.resetPasswordForEmail(email);
      if (!mounted) return;
      setState(() {
        _info =
            'Te enviamos un correo para restablecer tu contraseña a $email.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signInWithGoogle() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await widget.controller.signInWithGoogle();
      if (mounted && widget.controller.isCloudSignedIn) {
        widget.onAuthenticated?.call();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final configured = ctrl.isCloudConfigured;
    final syncError = _error ?? ctrl.cloudSyncError;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (syncError != null) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              syncError,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12.5),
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
              style: const TextStyle(color: Colors.greenAccent, fontSize: 12.5),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (!configured || _showProjectConfig) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF1B78D0).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: const Color(0xFF1B78D0).withValues(alpha: 0.35),
              ),
            ),
            child: const Text(
              'Configura tu proyecto Supabase (URL + Anon Key) y ejecuta la migración SQL de supabase/migrations/001_initial_collections.sql en tu proyecto.',
              style: TextStyle(fontSize: 12.5, height: 1.35),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _urlCtrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Supabase Project URL',
              hintText: 'https://tu-proyecto.supabase.co',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _anonKeyCtrl,
            decoration: const InputDecoration(
              labelText: 'Supabase Anon / Publishable Key',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (configured)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _showProjectConfig = false),
                  child: const Text('Cancelar'),
                ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _busy ? null : _saveSupabaseProject,
                icon: const Icon(Icons.link),
                label: const Text('Conectar Supabase'),
              ),
            ],
          ),
        ] else ...[
          FilledButton.icon(
            onPressed: _busy ? null : _signInWithGoogle,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black87,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            icon: const Icon(Icons.login),
            label: const Text(
              'Continuar con Google',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 16),
          const Row(
            children: [
              Expanded(child: Divider()),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  'o con correo y contraseña',
                  style: TextStyle(fontSize: 12, color: Colors.white54),
                ),
              ),
              Expanded(child: Divider()),
            ],
          ),
          const SizedBox(height: 14),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Iniciar sesión')),
              ButtonSegment(value: true, label: Text('Crear cuenta')),
            ],
            selected: {_isSignUp},
            onSelectionChanged: _busy
                ? null
                : (selection) => setState(() {
                    _isSignUp = selection.first;
                    _error = null;
                    _info = null;
                  }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'Correo electrónico',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passwordCtrl,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _submitEmailAuth(),
            decoration: const InputDecoration(
              labelText: 'Contraseña',
              border: OutlineInputBorder(),
            ),
          ),
          if (!_isSignUp)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : _resetPassword,
                child: const Text(
                  '¿Olvidaste tu contraseña?',
                  style: TextStyle(fontSize: 12.5),
                ),
              ),
            )
          else
            const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _submitEmailAuth,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF1B78D0),
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            child: Text(_isSignUp ? 'Crear cuenta' : 'Iniciar sesión'),
          ),
          if (!ctrl.hasCompileTimeCloudConfig) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _showProjectConfig = true),
              child: const Text('Cambiar proyecto Supabase'),
            ),
          ],
        ],
      ],
    );
  }
}
