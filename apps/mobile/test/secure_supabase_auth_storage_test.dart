import 'package:amalfi_mobile/core/session/secure_supabase_auth_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/secure_storage_fakes.dart';

const _namespace = 'cafe-amalfi-staging-test';
const _sessionKey = '$_namespace.auth-session';
const _sessionData = 'opaque-session-data';

SecureSupabaseAuthStorage _createStorage({
  required MemorySecureKeyValueStore secureStore,
  required MemoryLegacySessionStorage legacySession,
  required MemoryLegacyPkceStorage legacyPkce,
}) => SecureSupabaseAuthStorage(
  namespace: _namespace,
  secureStore: secureStore,
  legacySessionStorage: legacySession,
  legacyPkceStorage: legacyPkce,
);

void main() {
  test(
    'initializes without creating a session when legacy storage is empty',
    () async {
      final secureStore = MemorySecureKeyValueStore();
      final legacySession = MemoryLegacySessionStorage();
      final storage = _createStorage(
        secureStore: secureStore,
        legacySession: legacySession,
        legacyPkce: MemoryLegacyPkceStorage(),
      );

      await storage.initialize();

      expect(legacySession.initialized, isTrue);
      expect(await storage.hasAccessToken(), isFalse);
      expect(await storage.accessToken(), isNull);
      expect(secureStore.values, isEmpty);
    },
  );

  test(
    'migrates a legacy session only after secure read-back succeeds',
    () async {
      final secureStore = MemorySecureKeyValueStore();
      final legacySession = MemoryLegacySessionStorage(session: _sessionData);
      final storage = _createStorage(
        secureStore: secureStore,
        legacySession: legacySession,
        legacyPkce: MemoryLegacyPkceStorage(),
      );

      await storage.initialize();

      expect(secureStore.values[_sessionKey], _sessionData);
      expect(legacySession.session, isNull);
      expect(await storage.hasAccessToken(), isTrue);
      expect(await storage.accessToken(), _sessionData);
    },
  );

  test(
    'preserves both copies if an interrupted migration cannot be verified',
    () async {
      final secureStore = MemorySecureKeyValueStore()
        ..corruptNextReadAfterWrite = true;
      final legacySession = MemoryLegacySessionStorage(session: _sessionData);
      final storage = _createStorage(
        secureStore: secureStore,
        legacySession: legacySession,
        legacyPkce: MemoryLegacyPkceStorage(),
      );

      await expectLater(
        storage.initialize(),
        throwsA(
          isA<SecureStorageFailure>().having(
            (failure) => failure.operation,
            'operation',
            SecureStorageOperation.verify,
          ),
        ),
      );

      expect(secureStore.values[_sessionKey], _sessionData);
      expect(legacySession.session, _sessionData);
    },
  );

  test(
    'finishes an interrupted migration on the next initialization',
    () async {
      final secureStore = MemorySecureKeyValueStore();
      final legacySession = MemoryLegacySessionStorage(session: _sessionData)
        ..failNextRemoval = true;
      final firstAttempt = _createStorage(
        secureStore: secureStore,
        legacySession: legacySession,
        legacyPkce: MemoryLegacyPkceStorage(),
      );

      await expectLater(
        firstAttempt.initialize(),
        throwsA(isA<SecureStorageFailure>()),
      );
      expect(secureStore.values[_sessionKey], _sessionData);
      expect(legacySession.session, _sessionData);

      final retry = _createStorage(
        secureStore: secureStore,
        legacySession: legacySession,
        legacyPkce: MemoryLegacyPkceStorage(),
      );
      await retry.initialize();

      expect(await retry.accessToken(), _sessionData);
      expect(legacySession.session, isNull);
    },
  );

  test(
    'fails closed on conflicting session copies without deleting either',
    () async {
      final secureStore = MemorySecureKeyValueStore()
        ..values[_sessionKey] = 'secure-session';
      final legacySession = MemoryLegacySessionStorage(
        session: 'legacy-session',
      );
      final storage = _createStorage(
        secureStore: secureStore,
        legacySession: legacySession,
        legacyPkce: MemoryLegacyPkceStorage(),
      );

      await expectLater(
        storage.initialize(),
        throwsA(isA<SecureStorageFailure>()),
      );

      expect(secureStore.values[_sessionKey], 'secure-session');
      expect(legacySession.session, 'legacy-session');
    },
  );

  test(
    'wraps secure-store failures without exposing low-level error text',
    () async {
      final secureStore = MemorySecureKeyValueStore()
        ..readError = StateError('sensitive-session-value');
      final legacySession = MemoryLegacySessionStorage(session: _sessionData);
      final storage = _createStorage(
        secureStore: secureStore,
        legacySession: legacySession,
        legacyPkce: MemoryLegacyPkceStorage(),
      );

      try {
        await storage.initialize();
        fail('Expected secure initialization to fail.');
      } on SecureStorageFailure catch (error) {
        expect(error.toString(), isNot(contains('sensitive-session-value')));
        expect(legacySession.session, _sessionData);
      }
    },
  );

  test('persists and removes sessions through secure storage', () async {
    final secureStore = MemorySecureKeyValueStore();
    final legacySession = MemoryLegacySessionStorage();
    final storage = _createStorage(
      secureStore: secureStore,
      legacySession: legacySession,
      legacyPkce: MemoryLegacyPkceStorage(),
    );
    await storage.initialize();

    await storage.persistSession(_sessionData);
    expect(await storage.accessToken(), _sessionData);

    await storage.removePersistedSession();
    expect(await storage.hasAccessToken(), isFalse);
    expect(secureStore.values, isEmpty);
  });

  test('migrates and manages PKCE values in secure storage', () async {
    const verifierKey = 'supabase.auth.token-code-verifier';
    final secureStore = MemorySecureKeyValueStore();
    final legacyPkce = MemoryLegacyPkceStorage()
      ..values[verifierKey] = 'opaque-pkce-verifier';
    final storage = _createStorage(
      secureStore: secureStore,
      legacySession: MemoryLegacySessionStorage(),
      legacyPkce: legacyPkce,
    );
    await storage.initialize();

    expect(await storage.getItem(key: verifierKey), 'opaque-pkce-verifier');
    expect(legacyPkce.values, isEmpty);
    expect(
      secureStore.values['$_namespace.pkce.$verifierKey'],
      'opaque-pkce-verifier',
    );

    await storage.setItem(key: verifierKey, value: 'new-verifier');
    expect(await storage.getItem(key: verifierKey), 'new-verifier');
    await storage.removeItem(key: verifierKey);
    expect(await storage.getItem(key: verifierKey), isNull);
  });
}
