import 'package:flutter/material.dart';

import '../services/desktop_auth_service.dart';

class RemoteLoginScreen extends StatefulWidget {
  const RemoteLoginScreen({
    required this.auth,
    this.blockedReason,
    this.authorizedChild,
    super.key,
  });
  final DesktopAuthService auth;
  final String? blockedReason;
  final Widget? authorizedChild;

  @override
  State<RemoteLoginScreen> createState() => _RemoteLoginScreenState();
}

class _RemoteLoginScreenState extends State<RemoteLoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();

  Future<void> _login() async {
    try {
      await widget.auth.signIn(email: _email.text, password: _password.text);
    } on DesktopAuthException {
      /* The service exposes only a sanitized message. */
    } finally {
      if (mounted) _password.clear();
    }
  }

  Future<void> _restore() async {
    try {
      await widget.auth.restore();
    } on DesktopAuthException {
      /* Visible service state. */
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.auth,
    builder: (context, _) {
      final auth = widget.auth;
      final authorized = auth.authorization;
      final busy =
          auth.status == DesktopAuthStatus.loading ||
          auth.status == DesktopAuthStatus.signingOut;
      if (authorized != null &&
          widget.blockedReason == null &&
          widget.authorizedChild != null) {
        return Column(
          children: [
            Material(
              child: SafeArea(
                bottom: false,
                child: ListTile(
                  dense: true,
                  title: Text(
                    'Cuenta remota verificada · ${authorized.displayName}',
                  ),
                  subtitle: Text(
                    'Entorno ${auth.config.environment.label} · Sin permisos locales nuevos',
                  ),
                  trailing: TextButton(
                    onPressed: auth.signOut,
                    child: const Text('Cerrar sesión remota'),
                  ),
                ),
              ),
            ),
            Expanded(child: widget.authorizedChild!),
          ],
        );
      }
      return Scaffold(
        body: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Iniciar sesión Supabase',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Entorno ${auth.config.environment.label}. Requiere autorización remota; el PIN local no sustituye esta cuenta.',
                      ),
                      const SizedBox(height: 16),
                      if (busy) ...[
                        const Center(child: CircularProgressIndicator()),
                        const SizedBox(height: 12),
                        Text(
                          auth.status == DesktopAuthStatus.signingOut
                              ? 'Cerrando sesión…'
                              : 'Verificando sesión y permisos…',
                        ),
                      ] else if (authorized != null) ...[
                        Text(
                          widget.blockedReason ??
                              'Configuración remota bloqueada.',
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'No se sincroniza ni se crea una empresa o un administrador local automáticamente.',
                        ),
                      ] else ...[
                        TextField(
                          key: const ValueKey('remote-email'),
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            labelText: 'Correo electrónico',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const ValueKey('remote-password'),
                          controller: _password,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(
                            labelText: 'Contraseña',
                          ),
                          onSubmitted: (_) => _login(),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _login,
                          child: const Text('Entrar con cuenta remota'),
                        ),
                        TextButton(
                          onPressed: _restore,
                          child: const Text('Reintentar sesión guardada'),
                        ),
                      ],
                      if (auth.message != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          auth.message!,
                          key: const ValueKey('remote-auth-message'),
                        ),
                      ],
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: auth.status == DesktopAuthStatus.signingOut
                            ? null
                            : auth.signOut,
                        child: const Text('Cerrar sesión remota'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
