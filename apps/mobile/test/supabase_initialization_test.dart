import 'dart:convert';

import 'package:amalfi_mobile/core/config/mobile_config.dart';
import 'package:amalfi_mobile/core/session/secure_session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _config = MobileConfig(
  environment: 'staging',
  supabaseUrl: 'https://qkvwvaykkblpgzabvtkx.supabase.co',
  publishableKey: 'sb_publishable_unit_test',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    if (Supabase.instance.isInitialized) {
      await Supabase.instance.dispose();
    }
  });

  Future<void> initialize(SecureSessionStorage storage) async {
    await Supabase.initialize(
      url: _config.supabaseUrl,
      publishableKey: _config.publishableKey,
      httpClient: MockClient((request) async {
        if (request.method == 'POST' && request.url.path == '/auth/v1/logout') {
          return http.Response('', 204);
        }
        throw StateError(
          'Unexpected mocked request; real network is forbidden.',
        );
      }),
      authOptions: FlutterAuthClientOptions(
        localStorage: storage,
        pkceAsyncStorage: storage,
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      debug: false,
    );
  }

  test('Supabase initializes with empty secure auth storage offline', () async {
    final store = _FakeSecureStore();
    final storage = SecureSessionStorage(config: _config, store: store);
    await initialize(storage);

    expect(Supabase.instance.isInitialized, isTrue);
    expect(Supabase.instance.client.auth.currentSession, isNull);
    expect(store.values, isEmpty);
  });

  test('SDK restores synthetic session and persists mocked logout', () async {
    final store = _FakeSecureStore();
    final storage = SecureSessionStorage(config: _config, store: store);
    // Synthetic, non-expired session only; no real identity or remote refresh.
    await storage.persistSession(
      jsonEncode({
        'access_token': 'synthetic-access',
        'refresh_token': 'synthetic-refresh',
        'token_type': 'bearer',
        'user': {
          'id': 'synthetic-user-id',
          'app_metadata': <String, Object>{},
          'user_metadata': <String, Object>{},
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
    );
    await initialize(storage);
    // initialize launches recoverSession asynchronously; let it finish first.
    await Future<void>.delayed(Duration.zero);
    expect(Supabase.instance.client.auth.currentUser?.id, 'synthetic-user-id');

    await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    // Supabase's persistence listener runs asynchronously.
    await Future<void>.delayed(Duration.zero);
    expect(Supabase.instance.client.auth.currentSession, isNull);
    expect(await storage.hasAccessToken(), isFalse);
  });
}

class _FakeSecureStore implements SecureStore {
  final values = <String, String>{};

  @override
  Future<void> initialize() async {}

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}
