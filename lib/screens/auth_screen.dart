import 'package:flutter/material.dart';

import '../state/app_controller.dart';
import '../widgets/supabase_auth_form.dart';

/// Full-screen authentication gate rendered whenever a protected route is
/// accessed while Supabase is configured and the user has no active session.
class AuthScreen extends StatelessWidget {
  const AuthScreen({
    super.key,
    required this.controller,
    this.redirectReason,
  });

  final AppController controller;
  final String? redirectReason;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ListenableBuilder(
                    listenable: controller,
                    builder: (context, _) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Icon(
                            Icons.lock_outline,
                            size: 46,
                            color: Color(0xFF5CAEFF),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Super Woodpecker',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            redirectReason ??
                                'Inicia sesión con tu correo o Google para acceder a tus partidas, colecciones y progreso sincronizado.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white70,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 20),
                          SupabaseAuthForm(controller: controller),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
