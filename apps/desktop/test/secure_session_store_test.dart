import 'dart:convert';

import 'package:amalfi_pos_desktop/services/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeVault implements SessionVault {
  final Map<String, String> values = {};
  bool failWrite = false;
  bool failWriteTooLarge = false;
  bool failRead = false;
  bool failDelete = false;
  List<String?>? scriptedReads;
  int writes = 0;
  int deletes = 0;
  int reads = 0;
  int _readIndex = 0;

  @override
  Future<void> write(String key, String value) async {
    writes += 1;
    if (failWriteTooLarge) {
      throw const SessionStorageException(SessionStorageErrorKind.tooLarge);
    }
    if (failWrite) throw StateError('write failed');
    values[key] = value;
  }

  @override
  Future<String?> read(String key) async {
    reads += 1;
    if (failRead) throw StateError('read failed');
    final scripted = scriptedReads;
    if (scripted != null) {
      if (_readIndex >= scripted.length) return null;
      return scripted[_readIndex++];
    }
    return values[key];
  }

  @override
  Future<void> delete(String key) async {
    deletes += 1;
    if (failDelete) throw StateError('delete failed');
    values.remove(key);
  }
}

class _LegacyToken {
  _LegacyToken(this.value);

  String? value;
  bool failDelete = false;
  int deletions = 0;

  String? read() => value;

  void delete() {
    if (failDelete) throw StateError('legacy delete failed');
    deletions += 1;
    value = null;
  }
}

String _sessionJson(String accessToken) =>
    jsonEncode({'access_token': accessToken});

void main() {
  group('SecureSessionStore', () {
    late _FakeVault vault;
    late SecureSessionStore store;

    setUp(() {
      vault = _FakeVault();
      store = SecureSessionStore(vault: vault);
    });

    test('saves and reads a complete session', () async {
      final expiresAt = DateTime.utc(2026, 12, 31, 23, 59, 59);
      await store.save(
        SupabaseSession(
          accessToken: 'access-token',
          refreshToken: 'refresh-token',
          expiresAt: expiresAt,
          tokenType: 'bearer',
        ),
      );

      final loaded = await store.load();

      expect(loaded, isNotNull);
      expect(loaded!.accessToken, 'access-token');
      expect(loaded.refreshToken, 'refresh-token');
      expect(loaded.expiresAt, expiresAt);
      expect(loaded.tokenType, 'bearer');
      // The fake vault is intentionally a plain map; OS protection is the
      // real vault's job. Here we only assert the store serialises the session
      // as JSON under a single namespaced key.
      expect(vault.values.keys.single, store.vaultKey);
      expect(jsonDecode(vault.values.values.single), isA<Map<String, dynamic>>());
    });

    test('updates an existing session', () async {
      await store.save(const SupabaseSession(accessToken: 'first'));
      await store.update(const SupabaseSession(accessToken: 'second'));

      expect((await store.load())!.accessToken, 'second');
    });

    test('clears the session and treats a missing entry as success', () async {
      await store.save(const SupabaseSession(accessToken: 'access-token'));
      await store.clear();

      expect(await store.load(), isNull);
      await store.clear();
    });

    test('maps write failures to a typed error', () async {
      vault.failWrite = true;
      await expectLater(
        store.save(const SupabaseSession(accessToken: 'access-token')),
        throwsA(
          isA<SessionStorageException>().having(
            (error) => error.kind,
            'kind',
            SessionStorageErrorKind.write,
          ),
        ),
      );
    });

    test('propagates an oversized blob error without truncating the value',
        () async {
      vault.failWriteTooLarge = true;
      await expectLater(
        store.save(const SupabaseSession(accessToken: 'access-token')),
        throwsA(
          isA<SessionStorageException>().having(
            (error) => error.kind,
            'kind',
            SessionStorageErrorKind.tooLarge,
          ),
        ),
      );
      expect(vault.values, isEmpty);
    });

    test('maps read failures to a typed error', () async {
      vault.failRead = true;
      await expectLater(
        store.load(),
        throwsA(
          isA<SessionStorageException>().having(
            (error) => error.kind,
            'kind',
            SessionStorageErrorKind.read,
          ),
        ),
      );
    });

    test('maps delete failures to a typed error', () async {
      vault.failDelete = true;
      await expectLater(
        store.clear(),
        throwsA(
          isA<SessionStorageException>().having(
            (error) => error.kind,
            'kind',
            SessionStorageErrorKind.delete,
          ),
        ),
      );
    });

    test('rejects corrupt stored data', () async {
      vault.values[store.vaultKey] = 'not-json';
      await expectLater(
        store.load(),
        throwsA(
          isA<SessionStorageException>().having(
            (error) => error.kind,
            'kind',
            SessionStorageErrorKind.corrupt,
          ),
        ),
      );

      vault.values[store.vaultKey] = jsonEncode({'refresh_token': 'only'});
      await expectLater(
        store.load(),
        throwsA(
          isA<SessionStorageException>().having(
            (error) => error.kind,
            'kind',
            SessionStorageErrorKind.corrupt,
          ),
        ),
      );
    });

    test('rejects an empty access token programmatically', () async {
      expect(
        () => store.save(const SupabaseSession(accessToken: '   ')),
        throwsArgumentError,
      );
    });

    test('reports expiry from the stored timestamp', () {
      final session = SupabaseSession(
        accessToken: 'access-token',
        expiresAt: DateTime.utc(2026, 1, 1),
      );

      expect(session.isExpired(DateTime.utc(2026, 1, 2)), isTrue);
      expect(session.isExpired(DateTime.utc(2025, 12, 31)), isFalse);
      expect(
        const SupabaseSession(accessToken: 'access-token')
            .isExpired(DateTime.utc(2030)),
        isFalse,
      );
    });
  });

  group('Vault availability', () {
    late _FakeVault vault;
    late SecureSessionStore store;

    setUp(() {
      vault = _FakeVault();
      store = SecureSessionStore(vault: vault);
    });

    test('is available on an empty vault without writing or deleting',
        () async {
      expect(await store.isAvailable(), isTrue);
      expect(vault.writes, 0);
      expect(vault.deletes, 0);
      expect(vault.values, isEmpty);
    });

    test('is available with an existing session and leaves it untouched',
        () async {
      await store.save(const SupabaseSession(accessToken: 'access-token'));
      final before = Map.of(vault.values);
      final writesBefore = vault.writes;

      expect(await store.isAvailable(), isTrue);

      expect(vault.values, before);
      expect(vault.writes, writesBefore);
      expect(vault.deletes, 0);
    });

    test('is unavailable when the vault read fails, without writing', () async {
      vault.failRead = true;

      expect(await store.isAvailable(), isFalse);
      expect(vault.writes, 0);
      expect(vault.deletes, 0);
    });

    test('a read-only probe is repeated safely', () async {
      expect(await store.isAvailable(), isTrue);
      expect(await store.isAvailable(), isTrue);
      expect(vault.writes, 0);
      expect(vault.deletes, 0);
    });
  });

  group('Legacy migration', () {
    late _FakeVault vault;
    late SecureSessionStore store;

    setUp(() {
      vault = _FakeVault();
      store = SecureSessionStore(vault: vault);
    });

    test('migrates and only then deletes the legacy token', () async {
      final legacy = _LegacyToken('legacy-access-token');

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.migrated);
      expect(legacy.value, isNull);
      expect(legacy.deletions, 1);
      expect((await store.load())!.accessToken, 'legacy-access-token');
    });

    test('keeps the legacy token when the secure write fails', () async {
      final legacy = _LegacyToken('legacy-access-token');
      vault.failWrite = true;

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.failed);
      expect(result.error!.kind, SessionStorageErrorKind.write);
      expect(legacy.value, 'legacy-access-token');
      expect(legacy.deletions, 0);
    });

    test('keeps the legacy token when the read-back copy does not match',
        () async {
      final legacy = _LegacyToken('legacy-access-token');
      // First read (before writing) sees nothing; the verification read returns
      // a different token, simulating a tampered or broken secure copy.
      vault.scriptedReads = [null, _sessionJson('different-token')];

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.failed);
      expect(result.error!.kind, SessionStorageErrorKind.corrupt);
      expect(legacy.value, 'legacy-access-token');
      expect(legacy.deletions, 0);
    });

    test('keeps the verified secure copy when legacy deletion fails', () async {
      final legacy = _LegacyToken('legacy-access-token')..failDelete = true;

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.retryPending);
      expect(result.error!.kind, SessionStorageErrorKind.delete);
      expect(legacy.value, 'legacy-access-token');
      expect((await store.load())!.accessToken, 'legacy-access-token');
    });

    test('does nothing when there is no legacy session', () async {
      final result = await store.migrateLegacy(
        readLegacyAccessToken: () => null,
        deleteLegacyAccessToken: () => fail('must not delete'),
      );

      expect(result.status, LegacyMigrationStatus.noLegacySession);
      expect(vault.values, isEmpty);
    });

    test('does not overwrite a different secure session', () async {
      await store.save(const SupabaseSession(accessToken: 'current-token'));
      final legacy = _LegacyToken('legacy-access-token');

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.conflict);
      expect(legacy.value, 'legacy-access-token');
      expect(legacy.deletions, 0);
      expect((await store.load())!.accessToken, 'current-token');
    });

    test('treats peripheral whitespace as the same token', () async {
      await store.save(const SupabaseSession(accessToken: 'legacy-token'));
      final legacy = _LegacyToken('  legacy-token\t');
      final secureBefore = Map.of(vault.values);

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.migrated);
      expect(legacy.deletions, 1);
      expect(vault.values, secureBefore);
      expect((await store.load())!.accessToken, 'legacy-token');
    });

    test('trims the legacy token for the secure copy but not SQLite', () async {
      final legacy = _LegacyToken('  legacy-token  ');

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.migrated);
      expect((await store.load())!.accessToken, 'legacy-token');
      // The legacy row itself was deleted, never rewritten in place.
      expect(legacy.value, isNull);
      expect(legacy.deletions, 1);
    });

    test('still reports a real conflict when padded tokens differ', () async {
      await store.save(const SupabaseSession(accessToken: 'current-token'));
      final legacy = _LegacyToken('  legacy-access-token  ');

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.conflict);
      expect(legacy.value, '  legacy-access-token  ');
      expect(legacy.deletions, 0);
      expect((await store.load())!.accessToken, 'current-token');
    });

    test('keeps the legacy token when the vault rejects an oversized blob',
        () async {
      final legacy = _LegacyToken('legacy-access-token');
      vault.failWriteTooLarge = true;

      final result = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(result.status, LegacyMigrationStatus.failed);
      expect(result.error!.kind, SessionStorageErrorKind.tooLarge);
      expect(legacy.value, 'legacy-access-token');
      expect(legacy.deletions, 0);
      expect(vault.values, isEmpty);
    });

    test('is idempotent across restarts', () async {
      final legacy = _LegacyToken('legacy-access-token');

      final first = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );
      final second = await store.migrateLegacy(
        readLegacyAccessToken: legacy.read,
        deleteLegacyAccessToken: legacy.delete,
      );

      expect(first.status, LegacyMigrationStatus.migrated);
      expect(second.status, LegacyMigrationStatus.noLegacySession);
      expect(legacy.deletions, 1);
      expect((await store.load())!.accessToken, 'legacy-access-token');
    });

    test('reports a legacy read failure without touching secure storage',
        () async {
      final result = await store.migrateLegacy(
        readLegacyAccessToken: () => throw StateError('db unavailable'),
        deleteLegacyAccessToken: () => fail('must not delete'),
      );

      expect(result.status, LegacyMigrationStatus.failed);
      expect(result.error!.kind, SessionStorageErrorKind.read);
      expect(vault.values, isEmpty);
    });
  });

  group('Log hygiene', () {
    test('storage errors never include the cause or token', () async {
      const token = 'very-secret-token';
      final vault = _FakeVault()..failWrite = true;
      final store = SecureSessionStore(vault: vault);

      try {
        await store.save(const SupabaseSession(accessToken: token));
        fail('expected a storage error');
      } on SessionStorageException catch (error) {
        expect(error.toString(), isNot(contains(token)));
        expect(error.toString(), isNot(contains('write failed')));
        // The runtime type is enough to diagnose without echoing the message.
        expect(error.toString(), contains('cause=StateError'));
      }
    });

    test('keeps a Win32-style numeric cause as a safe code', () {
      const error = SessionStorageException(SessionStorageErrorKind.write, 5);
      expect(error.toString(), 'SessionStorageException(write, code=5)');
    });

    test('never prints a String cause, even if it contains a token', () {
      const token = 'very-secret-token';
      const error = SessionStorageException(SessionStorageErrorKind.write, token);
      expect(error.toString(), isNot(contains(token)));
      expect(error.toString(), contains('cause=String'));
    });

    test('nests a storage cause by kind only', () {
      const inner = SessionStorageException(SessionStorageErrorKind.tooLarge);
      const error = SessionStorageException(SessionStorageErrorKind.write, inner);
      expect(
        error.toString(),
        'SessionStorageException(write, '
        'cause=SessionStorageException(tooLarge))',
      );
    });

    test('describes an absent cause without placeholders', () {
      const error = SessionStorageException(SessionStorageErrorKind.unavailable);
      expect(error.toString(), 'SessionStorageException(unavailable)');
    });
  });
}
