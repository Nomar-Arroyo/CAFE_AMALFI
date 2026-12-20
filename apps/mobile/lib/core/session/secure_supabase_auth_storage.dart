import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum SecureStorageOperation { initialize, read, write, delete, migrate, verify }

class SecureStorageFailure implements Exception {
  const SecureStorageFailure(this.operation);

  final SecureStorageOperation operation;

  String get userMessage =>
      'No se pudo acceder al almacenamiento seguro de la sesión.';

  @override
  String toString() => 'Secure storage failed during ${operation.name}.';
}

abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore({required String namespace})
    : _storage = FlutterSecureStorage(
        aOptions: AndroidOptions(
          resetOnError: false,
          storageNamespace: namespace,
        ),
        iOptions: const IOSOptions(
          accessibility: KeychainAccessibility.unlocked,
        ),
      );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class SecureSupabaseAuthStorage implements LocalStorage, GotrueAsyncStorage {
  SecureSupabaseAuthStorage({
    required this.namespace,
    required this.secureStore,
    required this.legacySessionStorage,
    required this.legacyPkceStorage,
  });

  factory SecureSupabaseAuthStorage.forSupabaseUrl({
    required String supabaseUrl,
    required String environment,
  }) {
    final projectRef = Uri.parse(supabaseUrl).host.split('.').first;
    final namespace = 'cafe-amalfi-$environment-$projectRef';

    return SecureSupabaseAuthStorage(
      namespace: namespace,
      secureStore: FlutterSecureKeyValueStore(namespace: namespace),
      legacySessionStorage: SharedPreferencesLocalStorage(
        persistSessionKey: 'sb-$projectRef-auth-token',
      ),
      legacyPkceStorage: SharedPreferencesGotrueAsyncStorage(),
    );
  }

  static const _sessionSuffix = 'auth-session';
  static const _pkcePrefix = 'pkce.';

  final String namespace;
  final SecureKeyValueStore secureStore;
  final LocalStorage legacySessionStorage;
  final GotrueAsyncStorage legacyPkceStorage;
  bool _initialized = false;

  String get _sessionKey => '$namespace.$_sessionSuffix';

  String _pkceKey(String key) => '$namespace.$_pkcePrefix$key';

  @override
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }

    await _run(SecureStorageOperation.initialize, () async {
      await legacySessionStorage.initialize();

      final secureSession = await secureStore.read(_sessionKey);
      final hasLegacySession = await legacySessionStorage.hasAccessToken();
      final legacySession = hasLegacySession
          ? await legacySessionStorage.accessToken()
          : null;

      if (secureSession != null) {
        if (secureSession.isEmpty) {
          throw const SecureStorageFailure(SecureStorageOperation.verify);
        }
        if (hasLegacySession) {
          if (legacySession == null || legacySession != secureSession) {
            throw const SecureStorageFailure(SecureStorageOperation.migrate);
          }
          await legacySessionStorage.removePersistedSession();
        }
      } else if (hasLegacySession) {
        if (legacySession == null || legacySession.isEmpty) {
          throw const SecureStorageFailure(SecureStorageOperation.migrate);
        }
        await _writeAndVerify(_sessionKey, legacySession);
        await legacySessionStorage.removePersistedSession();
      }

      _initialized = true;
    });
  }

  @override
  Future<bool> hasAccessToken() async {
    _requireInitialized();
    return _run(SecureStorageOperation.read, () async {
      final session = await secureStore.read(_sessionKey);
      if (session != null && session.isEmpty) {
        throw const SecureStorageFailure(SecureStorageOperation.verify);
      }
      return session != null;
    });
  }

  @override
  Future<String?> accessToken() async {
    _requireInitialized();
    return _run(SecureStorageOperation.read, () async {
      final session = await secureStore.read(_sessionKey);
      if (session != null && session.isEmpty) {
        throw const SecureStorageFailure(SecureStorageOperation.verify);
      }
      return session;
    });
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    _requireInitialized();
    if (persistSessionString.isEmpty) {
      throw const SecureStorageFailure(SecureStorageOperation.write);
    }

    await _run(SecureStorageOperation.write, () async {
      await _writeAndVerify(_sessionKey, persistSessionString);
      await legacySessionStorage.removePersistedSession();
    });
  }

  @override
  Future<void> removePersistedSession() async {
    _requireInitialized();
    await _run(SecureStorageOperation.delete, () async {
      await legacySessionStorage.removePersistedSession();
      await secureStore.delete(_sessionKey);
      if (await secureStore.read(_sessionKey) != null) {
        throw const SecureStorageFailure(SecureStorageOperation.verify);
      }
    });
  }

  @override
  Future<String?> getItem({required String key}) async {
    _requireInitialized();
    return _run(SecureStorageOperation.read, () async {
      final secureKey = _pkceKey(key);
      final secureValue = await secureStore.read(secureKey);
      final legacyValue = await legacyPkceStorage.getItem(key: key);

      if (secureValue != null) {
        if (secureValue.isEmpty) {
          throw const SecureStorageFailure(SecureStorageOperation.verify);
        }
        if (legacyValue != null) {
          if (legacyValue != secureValue) {
            throw const SecureStorageFailure(SecureStorageOperation.migrate);
          }
          await legacyPkceStorage.removeItem(key: key);
        }
        return secureValue;
      }

      if (legacyValue == null) {
        return null;
      }
      if (legacyValue.isEmpty) {
        throw const SecureStorageFailure(SecureStorageOperation.migrate);
      }

      await _writeAndVerify(secureKey, legacyValue);
      await legacyPkceStorage.removeItem(key: key);
      return legacyValue;
    });
  }

  @override
  Future<void> setItem({required String key, required String value}) async {
    _requireInitialized();
    if (value.isEmpty) {
      throw const SecureStorageFailure(SecureStorageOperation.write);
    }
    await _run(SecureStorageOperation.write, () async {
      await _writeAndVerify(_pkceKey(key), value);
      await legacyPkceStorage.removeItem(key: key);
    });
  }

  @override
  Future<void> removeItem({required String key}) async {
    _requireInitialized();
    await _run(SecureStorageOperation.delete, () async {
      await legacyPkceStorage.removeItem(key: key);
      final secureKey = _pkceKey(key);
      await secureStore.delete(secureKey);
      if (await secureStore.read(secureKey) != null) {
        throw const SecureStorageFailure(SecureStorageOperation.verify);
      }
    });
  }

  void _requireInitialized() {
    if (!_initialized) {
      throw const SecureStorageFailure(SecureStorageOperation.initialize);
    }
  }

  Future<void> _writeAndVerify(String key, String value) async {
    await secureStore.write(key, value);
    if (await secureStore.read(key) != value) {
      throw const SecureStorageFailure(SecureStorageOperation.verify);
    }
  }

  Future<T> _run<T>(
    SecureStorageOperation operation,
    Future<T> Function() action,
  ) async {
    try {
      return await action();
    } on SecureStorageFailure {
      rethrow;
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(SecureStorageFailure(operation), stackTrace);
    }
  }
}
