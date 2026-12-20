import 'package:amalfi_mobile/core/config/mobile_config.dart';
import 'package:amalfi_mobile/core/session/secure_session_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _staging = MobileConfig(
  environment: 'staging',
  supabaseUrl: 'https://qkvwvaykkblpgzabvtkx.supabase.co',
  publishableKey: 'sb_publishable_unit_test',
);
const _production = MobileConfig(
  environment: 'production',
  supabaseUrl: 'https://sqgjtcfjkoolpcoyyqph.supabase.co',
  publishableKey: 'sb_publishable_unit_test',
);
const _session =
    '{"access_token":"synthetic-access",'
    '"refresh_token":"synthetic-refresh"}';

void main() {
  late _FakeSecureStore store;
  late SecureSessionStorage storage;

  setUp(() {
    store = _FakeSecureStore();
    storage = SecureSessionStorage(config: _staging, store: store);
  });

  test('empty secure storage starts without a session', () async {
    await storage.initialize();
    expect(store.initialized, isTrue);
    expect(await storage.hasAccessToken(), isFalse);
    expect(await storage.accessToken(), isNull);
    expect(store.values, isEmpty);
  });

  test('persists full session and restores through a fresh adapter', () async {
    await storage.persistSession(_session);
    final restarted = SecureSessionStorage(config: _staging, store: store);
    await restarted.initialize();
    expect(await restarted.hasAccessToken(), isTrue);
    expect(await restarted.accessToken() == _session, isTrue);
    expect(
      store.values.keys.single,
      'amalfi.staging.qkvwvaykkblpgzabvtkx.supabase.co.auth-session',
    );
  });

  test('refreshed session replaces the previous secure value', () async {
    await storage.persistSession(_session);
    await storage.persistSession('synthetic-refreshed-session');
    expect(
      await storage.accessToken() == 'synthetic-refreshed-session',
      isTrue,
    );
    expect(store.values.length, 1);
  });

  test('logout removes only the selected project session', () async {
    final production = SecureSessionStorage(config: _production, store: store);
    await storage.persistSession(_session);
    await production.persistSession('synthetic-production-session');
    await storage.removePersistedSession();
    await storage.removePersistedSession();
    expect(await storage.hasAccessToken(), isFalse);
    expect(await storage.accessToken(), isNull);
    expect(await production.hasAccessToken(), isTrue);
  });

  test('production never restores staging session', () async {
    await storage.persistSession(_session);
    final production = SecureSessionStorage(config: _production, store: store);
    expect(await production.hasAccessToken(), isFalse);
    expect(await production.accessToken(), isNull);
  });

  test('PKCE verifier uses secure storage separately from session', () async {
    await storage.persistSession(_session);
    await storage.setItem(key: 'verifier', value: 'synthetic-verifier');
    final restarted = SecureSessionStorage(config: _staging, store: store);
    expect(
      await restarted.getItem(key: 'verifier') == 'synthetic-verifier',
      isTrue,
    );
    expect(
      store.values.keys,
      contains('amalfi.staging.qkvwvaykkblpgzabvtkx.supabase.co.pkce.verifier'),
    );
    final production = SecureSessionStorage(config: _production, store: store);
    expect(await production.getItem(key: 'verifier'), isNull);
    await storage.removeItem(key: 'verifier');
    expect(await storage.getItem(key: 'verifier'), isNull);
    expect(await storage.hasAccessToken(), isTrue);
  });

  test('empty stored value is not an authenticated session', () async {
    await storage.persistSession('');
    expect(await storage.hasAccessToken(), isFalse);
  });

  test('unauthorized config cannot create a session adapter', () {
    expect(
      () => SecureSessionStorage(
        config: const MobileConfig(
          environment: '',
          supabaseUrl: 'not a URL',
          publishableKey: '',
        ),
        store: store,
      ),
      throwsArgumentError,
    );
    expect(store.values, isEmpty);
  });

  test(
    'secure storage failure never falls back or exposes raw errors',
    () async {
      store.fail = true;
      final sanitized = throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'sanitized message',
          'No se pudo acceder al almacenamiento seguro de sesión.',
        ),
      );
      await expectLater(storage.initialize(), sanitized);
      await expectLater(storage.hasAccessToken(), sanitized);
      await expectLater(storage.accessToken(), sanitized);
      await expectLater(storage.persistSession(_session), sanitized);
      await expectLater(storage.removePersistedSession(), sanitized);
      await expectLater(storage.getItem(key: 'verifier'), sanitized);
      await expectLater(
        storage.setItem(key: 'verifier', value: 'synthetic'),
        sanitized,
      );
      await expectLater(storage.removeItem(key: 'verifier'), sanitized);
      expect(store.values, isEmpty);
    },
  );
}

class _FakeSecureStore implements SecureStore {
  final values = <String, String>{};
  bool initialized = false;
  bool fail = false;

  void _check() {
    if (fail) {
      throw StateError('synthetic-sensitive-platform-error');
    }
  }

  @override
  Future<void> initialize() async {
    _check();
    initialized = true;
  }

  @override
  Future<String?> read(String key) async {
    _check();
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    _check();
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _check();
    values.remove(key);
  }
}
