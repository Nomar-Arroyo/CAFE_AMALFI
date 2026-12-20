import 'dart:io';

import 'package:data_local/data_local.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'services/catalog_sync_service.dart';
import 'services/desktop_sync_service.dart';
import 'services/desktop_auth_service.dart';
import 'services/desktop_remote_access.dart';
import 'services/desktop_sync_runner.dart';
import 'services/rpc_invoker.dart';
import 'services/session_store.dart';
import 'services/supabase_config.dart';
import 'services/supabase_sync_transport.dart';
import 'services/windows_credential_vault.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  final directory = await getApplicationSupportDirectory();
  final dataDirectory = Directory(
    '${directory.path}${Platform.pathSeparator}Caffe Amalfi POS',
  );
  await dataDirectory.create(recursive: true);
  final database = await LocalDatabase.open(
    '${dataDirectory.path}${Platform.pathSeparator}amalfi_pos.sqlite3',
  );

  SupabaseConfig? config;
  String? configurationError;
  try {
    config = SupabaseConfig.fromEnvironment();
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_ANON_KEY');
    const environment = String.fromEnvironment('SUPABASE_ENVIRONMENT');
    if (config == null &&
        (url.isNotEmpty || key.isNotEmpty || environment.isNotEmpty)) {
      configurationError = 'Configuración Supabase incompleta. No se permite acceso remoto ni modo local implícito.';
    }
  } on ArgumentError {
    configurationError = 'Configuración Supabase inválida. Revisa el entorno, host permitido y clave pública.';
  }

  final legacyStore = await _openSessionStore(database);
  DesktopAuthService? auth;
  DesktopSyncRunner? runner;
  SupabaseRpcInvoker? invoker;
  if (config != null && legacyStore != null) {
    auth = DesktopAuthService(
      config: config,
      store: SecureSessionStore(
        vault: WindowsCredentialVault(),
        vaultKey: DesktopAuthService.vaultKey(config),
      ),
      legacyStore: legacyStore,
    );
    final activeAuth = auth;
    invoker = SupabaseRpcInvoker.fromConfig(
      config: config,
      accessTokenProvider: () async {
        final token = await activeAuth.accessToken();
        return remoteRuntimeAllowed(database, activeAuth) ? token : null;
      },
    );
    try {
      final runtime = await _openSyncService(database, dataDirectory, invoker);
      runner = DesktopSyncRunner(
        canRun: () => remoteRuntimeAllowed(database, activeAuth),
        runSync: () async {
          if (activeAuth.authorization?.permissions.contains('sales.create') ==
              true) {
            await runtime.syncService.synchronize();
          }
        },
        pullCatalog: () async {
          if (activeAuth.authorization?.permissions.contains('catalog.read') ==
              true) {
            await runtime.catalogService.pull();
          }
        },
      );
    } catch (_) {
      configurationError = 'No se pudo preparar la sincronización local. El acceso remoto está bloqueado.';
    }
  } else if (config != null) {
    configurationError = 'El almacén seguro de Windows no está disponible. El acceso remoto está bloqueado.';
  }
  runApp(
    AmalfiDesktopApp(
      database: database,
      auth: auth,
      remoteConfigurationError: configurationError,
      onRemoteReady: runner?.start,
      onRemoteStopped: runner?.stop,
      onRemoteDispose: () {
        runner?.dispose();
        invoker?.close();
      },
    ),
  );
}

/// Prepares secure session storage and, if needed, migrates the legacy
/// plaintext token out of SQLite.
///
/// Returns `null` when secure storage is unavailable or migration failed. In
/// that case sync stays disabled: the app never falls back to reading a JWT
/// from SQLite.
Future<SecureSessionStore?> _openSessionStore(LocalDatabase database) async {
  if (!Platform.isWindows) {
    debugPrint(
      'Almacenamiento seguro no disponible en esta plataforma; '
      'sincronización deshabilitada.',
    );
    return null;
  }

  final store = SecureSessionStore(vault: WindowsCredentialVault());
  try {
    final migration = await store.migrateLegacy(
      readLegacyAccessToken: () =>
          database.getLocalPreference('supabase.access_token'),
      deleteLegacyAccessToken: () =>
          database.removeLocalPreference('supabase.access_token'),
    );
    switch (migration.status) {
      case LegacyMigrationStatus.noLegacySession:
        break;
      case LegacyMigrationStatus.migrated:
        debugPrint('Sesión local migrada al almacenamiento seguro.');
        break;
      case LegacyMigrationStatus.retryPending:
        debugPrint(
          'La sesión segura se guardó, pero no se pudo borrar la copia '
          'legacy; se reintentará al iniciar.',
        );
        break;
      case LegacyMigrationStatus.conflict:
        debugPrint(
          'Existe una sesión segura distinta de la copia legacy; '
          'no se borró la copia legacy.',
        );
        break;
      case LegacyMigrationStatus.failed:
        debugPrint(
          'No se pudo migrar la sesión legacy '
          '(${migration.error?.kind.name ?? 'desconocido'}); '
          'sincronización deshabilitada.',
        );
        return null;
    }
  } catch (error) {
    // Deliberately logs only the exception type: no token or key.
    debugPrint(
      'Almacenamiento seguro no disponible (${error.runtimeType}); '
      'sincronización deshabilitada.',
    );
    return null;
  }

  // Probe the vault even when there was no legacy token. This is a read-only
  // check: it never creates a fake session nor modifies an existing credential.
  if (!await store.isAvailable()) {
    debugPrint(
      'Almacenamiento seguro no disponible; sincronización deshabilitada.',
    );
    return null;
  }
  return store;
}

class _SyncRuntime {
  const _SyncRuntime({required this.syncService, required this.catalogService});

  final DesktopSyncService syncService;
  final CatalogSyncService catalogService;
}

Future<_SyncRuntime> _openSyncService(
  LocalDatabase database,
  Directory dataDirectory,
  RpcInvoker invoker,
) async {
  final syncService = await DesktopSyncService.open(
    database: database,
    transport: SupabaseSyncTransport(invoker: invoker),
    snapshotPath:
        '${dataDirectory.path}${Platform.pathSeparator}sync_state.json',
  );
  return _SyncRuntime(
    syncService: syncService,
    catalogService: CatalogSyncService(database: database, invoker: invoker),
  );
}
