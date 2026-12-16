import 'dart:async';
import 'dart:io';

import 'package:data_local/data_local.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'services/catalog_sync_service.dart';
import 'services/desktop_sync_service.dart';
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

  final sessionStore = await _openSessionStore(database);
  final syncRuntime = await _openSyncService(
    database,
    dataDirectory,
    sessionStore,
  );
  if (syncRuntime != null) {
    if (syncRuntime.syncService.restoreWarning != null) {
      debugPrint(syncRuntime.syncService.restoreWarning);
    }
    _startSync(syncRuntime, sessionStore!);
  }

  runApp(AmalfiDesktopApp(database: database));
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
  const _SyncRuntime({
    required this.syncService,
    required this.catalogService,
  });

  final DesktopSyncService syncService;
  final CatalogSyncService catalogService;
}

Future<_SyncRuntime?> _openSyncService(
  LocalDatabase database,
  Directory dataDirectory,
  SecureSessionStore? sessionStore,
) async {
  if (sessionStore == null) return null;

  final SupabaseConfig config;
  try {
    final configured = SupabaseConfig.fromEnvironment();
    if (configured == null) return null;
    config = configured;
  } on ArgumentError catch (error) {
    debugPrint('Configuración Supabase inválida: ${error.message}');
    return null;
  }

  final invoker = SupabaseRpcInvoker.fromConfig(
    config: config,
    accessTokenProvider: () async {
      try {
        return (await sessionStore.load())?.accessToken;
      } on SessionStorageException catch (error) {
        // Returning null blocks the call instead of using an insecure token.
        debugPrint('Lectura de sesión segura falló (${error.kind.name}).');
        return null;
      }
    },
  );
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

void _startSync(_SyncRuntime runtime, SecureSessionStore sessionStore) {
  final service = runtime.syncService;
  final catalog = runtime.catalogService;
  Future<void> run() async {
    final SupabaseSession? session;
    try {
      session = await sessionStore.load();
    } on SessionStorageException catch (error) {
      debugPrint('Lectura de sesión segura falló (${error.kind.name}).');
      return;
    }
    if (session == null || session.isEmpty) return;
    if (session.isExpired(DateTime.now())) {
      debugPrint(
        'La sesión de Supabase está expirada localmente; '
        'se omite la sincronización.',
      );
      return;
    }
    try {
      final summary = await service.synchronize();
      if (summary.warning != null) debugPrint(summary.warning);
    } catch (error) {
      // Only the type: a caught error must never print token material.
      debugPrint('Sincronización no disponible (${error.runtimeType}).');
    }
    try {
      final catalogSummary = await catalog.pull();
      if (!catalogSummary.isEmpty) {
        debugPrint('Catálogo actualizado: $catalogSummary');
      }
    } catch (error) {
      debugPrint('Descarga de catálogo no disponible (${error.runtimeType}).');
    }
  }

  unawaited(run());
  Timer.periodic(const Duration(seconds: 45), (_) => unawaited(run()));
}
