import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/mobile_config.dart';

/// The production implementation must use platform secure storage only.
abstract interface class SecureStore {
  Future<void> initialize();
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Supabase's accessToken API reads the entire serialized session, not just JWT.
/// Session and PKCE data are isolated by environment and approved project host.
class SecureSessionStorage extends LocalStorage implements GotrueAsyncStorage {
  SecureSessionStorage({required MobileConfig config, required this.store}) {
    if (!config.isValid) {
      throw ArgumentError('La configuración de Supabase no está autorizada.');
    }
    _namespace =
        'amalfi.${config.environment}.${Uri.parse(config.supabaseUrl).host}';
  }

  final SecureStore store;
  late final String _namespace;
  String get _sessionKey => '$_namespace.auth-session';

  @override
  Future<void> initialize() => _guard(store.initialize);

  @override
  Future<bool> hasAccessToken() async {
    final session = await accessToken();
    return session != null && session.isNotEmpty;
  }

  @override
  Future<String?> accessToken() => _guard(() => store.read(_sessionKey));

  @override
  Future<void> persistSession(String persistSessionString) =>
      _guard(() => store.write(_sessionKey, persistSessionString));

  @override
  Future<void> removePersistedSession() =>
      _guard(() => store.delete(_sessionKey));

  @override
  Future<String?> getItem({required String key}) =>
      _guard(() => store.read('$_namespace.pkce.$key'));

  @override
  Future<void> setItem({required String key, required String value}) =>
      _guard(() => store.write('$_namespace.pkce.$key', value));

  @override
  Future<void> removeItem({required String key}) =>
      _guard(() => store.delete('$_namespace.pkce.$key'));

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (_) {
      // SDK warnings must never receive platform errors containing session data.
      throw StateError(
        'No se pudo acceder al almacenamiento seguro de sesión.',
      );
    }
  }
}
