import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config/mobile_config.dart';
import 'core/config/ui_preview_config.dart';
import 'core/session/flutter_secure_store.dart';
import 'core/session/manager_backend.dart';
import 'core/session/secure_session_storage.dart';
import 'core/session/supabase_manager_backend.dart';
import 'core/theme/amalfi_theme.dart';
import 'features/authentication/presentation/login_screen.dart';
import 'features/manager/manager_app_shell.dart';
import 'features/manager/profile/manager_profile.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (UiPreviewConfig.isRejectedInRelease) {
    runApp(
      const ConfigurationRequiredApp(
        message: 'UI Preview no está permitido en compilaciones Release.',
      ),
    );
    return;
  }
  if (UiPreviewConfig.isEnabled) {
    runApp(const AmalfiMobileApp.preview());
    return;
  }

  const config = MobileConfig.fromEnvironment;
  if (!config.isValid) {
    runApp(ConfigurationRequiredApp(message: config.configurationError!));
    return;
  }

  final sessionStorage = SecureSessionStorage(
    config: config,
    store: FlutterSecureStore(),
  );
  try {
    await Supabase.initialize(
      url: config.supabaseUrl,
      publishableKey: config.publishableKey,
      authOptions: FlutterAuthClientOptions(
        localStorage: sessionStorage,
        pkceAsyncStorage: sessionStorage,
      ),
      debug: false,
    );
  } catch (_) {
    // Never expose platform/SDK errors that might contain session data.
    runApp(
      const ConfigurationRequiredApp(
        message:
            'No se pudo iniciar la sesión de forma segura. '
            'El acceso permanece bloqueado.',
      ),
    );
    return;
  }
  runApp(
    AmalfiMobileApp(backend: SupabaseManagerBackend(Supabase.instance.client)),
  );
}

class AmalfiMobileApp extends StatefulWidget {
  const AmalfiMobileApp({required this.backend, super.key});
  const AmalfiMobileApp.preview({super.key}) : backend = null;

  final ManagerBackend? backend;
  bool get isPreview => backend == null;

  @override
  State<AmalfiMobileApp> createState() => _AmalfiMobileAppState();
}

class _AmalfiMobileAppState extends State<AmalfiMobileApp> {
  ThemeMode _themeMode = ThemeMode.light;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Café Amalfi',
    debugShowCheckedModeBanner: false,
    theme: AmalfiTheme.light(),
    darkTheme: AmalfiTheme.dark(),
    themeMode: _themeMode,
    home: widget.isPreview
        ? ManagerAppShell(
            profile: null,
            themeMode: _themeMode,
            onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
            onSignOut: () async {},
            isPreview: true,
          )
        : _SessionGate(
            backend: widget.backend!,
            themeMode: _themeMode,
            onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
          ),
  );
}

class _SessionGate extends StatefulWidget {
  const _SessionGate({
    required this.backend,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ManagerBackend backend;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<_SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<_SessionGate> {
  late String? _userId;
  Future<_ProfileLoadResult>? _profileFuture;
  StreamSubscription<String?>? _authSubscription;

  @override
  void initState() {
    super.initState();
    _userId = widget.backend.currentUserId;
    if (_userId != null) {
      _profileFuture = _loadCurrentProfile();
    }
    _authSubscription = widget.backend.userIdChanges.listen(_handleUserChange);
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  void _handleUserChange(String? userId) {
    if (!mounted || userId == _userId) {
      return;
    }
    setState(() {
      _userId = userId;
      _profileFuture = userId == null ? null : _loadCurrentProfile();
    });
  }

  Future<void> _retryProfile() async {
    setState(() {
      _profileFuture = _loadCurrentProfile();
    });
  }

  Future<_ProfileLoadResult> _loadCurrentProfile() =>
      Future<ManagerProfile>.sync(widget.backend.loadCurrentProfile)
          .then<_ProfileLoadResult>(
            _ProfileLoaded.new,
            onError: (Object error, StackTrace stackTrace) =>
                _ProfileLoadFailed(
                  error is ProfileAccessFailure
                      ? error.message
                      : 'No se pudo confirmar el perfil y sus permisos. '
                            'El acceso se bloqueó por seguridad.',
                ),
          );

  @override
  Widget build(BuildContext context) {
    if (_userId == null) {
      return LoginScreen(backend: widget.backend);
    }

    final profileFuture = _profileFuture;
    if (profileFuture == null) {
      return const _LoadingScreen();
    }

    return FutureBuilder<_ProfileLoadResult>(
      future: profileFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _LoadingScreen();
        }

        final result = snapshot.data;
        if (result is _ProfileLoaded && result.profile.canAccessManagerHome) {
          return ManagerAppShell(
            profile: result.profile,
            themeMode: widget.themeMode,
            onThemeModeChanged: widget.onThemeModeChanged,
            onSignOut: widget.backend.signOut,
            isPreview: false,
          );
        }

        final message = result is _ProfileLoadFailed
            ? result.message
            : 'No se pudo confirmar el perfil y sus permisos. '
                  'El acceso se bloqueó por seguridad.';
        return _ProfileAccessScreen(
          message: message,
          onRetry: _retryProfile,
          onSignOut: widget.backend.signOut,
        );
      },
    );
  }
}

sealed class _ProfileLoadResult {
  const _ProfileLoadResult();
}

class _ProfileLoaded extends _ProfileLoadResult {
  const _ProfileLoaded(this.profile);

  final ManagerProfile profile;
}

class _ProfileLoadFailed extends _ProfileLoadResult {
  const _ProfileLoadFailed(this.message);

  final String message;
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class _ProfileAccessScreen extends StatefulWidget {
  const _ProfileAccessScreen({
    required this.message,
    required this.onRetry,
    required this.onSignOut,
  });

  final String message;
  final Future<void> Function() onRetry;
  final Future<void> Function() onSignOut;

  @override
  State<_ProfileAccessScreen> createState() => _ProfileAccessScreenState();
}

class _ProfileAccessScreenState extends State<_ProfileAccessScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on AuthenticationFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Acceso gerencial')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 48),
              const SizedBox(height: 16),
              Text(
                'Acceso no disponible',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              Text(widget.message, textAlign: TextAlign.center),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy ? null : () => _run(widget.onRetry),
                child: const Text('Reintentar verificación'),
              ),
              TextButton(
                onPressed: _busy ? null : () => _run(widget.onSignOut),
                child: const Text('Cerrar sesión'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ConfigurationRequiredApp extends StatelessWidget {
  const ConfigurationRequiredApp({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Café Amalfi',
    home: Scaffold(
      appBar: AppBar(title: const Text('Café Amalfi')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      ),
    ),
  );
}
