import 'dart:async';
import 'dart:convert';

import 'package:amalfi_pos_desktop/app.dart';
import 'package:amalfi_pos_desktop/services/desktop_auth_service.dart';
import 'package:amalfi_pos_desktop/services/desktop_remote_access.dart';
import 'package:amalfi_pos_desktop/services/session_store.dart';
import 'package:amalfi_pos_desktop/services/supabase_config.dart';
import 'package:data_local/data_local.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const profileId = '11111111-1111-4111-8111-111111111111';
const orgId = '22222222-2222-4222-8222-222222222222';
const branchId = '33333333-3333-4333-8333-333333333333';
const roleId = '44444444-4444-4444-8444-444444444444';
const terminalId = '66666666-6666-4666-8666-666666666666';
const warehouseId = '77777777-7777-4777-8777-777777777777';
const cashId = '88888888-8888-4888-8888-888888888888';
final now = DateTime.utc(2026, 12, 16, 12);
final config = SupabaseConfig(
  url: 'https://qkvwvaykkblpgzabvtkx.supabase.co',
  anonKey: 'sb_publishable_synthetic',
  environment: SupabaseEnvironment.staging,
);

class FakeVault implements SessionVault {
  final values = <String, String>{};
  bool failRead = false;
  bool failWrite = false;
  bool failDelete = false;
  Completer<void>? writeGate;
  Completer<void>? writeStarted;

  @override
  Future<String?> read(String key) async {
    if (failRead) throw StateError('secret-read-cause');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writeStarted?.complete();
    if (writeGate != null) await writeGate!.future;
    if (failWrite) throw StateError('secret-write-cause');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (failDelete) throw StateError('secret-delete-cause');
    values.remove(key);
  }
}

class Fixture {
  Fixture({this.override, this.legacy, FakeVault? vault})
    : vault = vault ?? FakeVault() {
    store = SecureSessionStore(
      vault: this.vault,
      vaultKey: DesktopAuthService.vaultKey(config),
    );
    client = MockClient((request) async {
      requests.add(request);
      expect(request.url.scheme, 'https');
      expect(request.url.host, config.baseUrl.host);
      expect(request.followRedirects, isFalse);
      final replaced = await override?.call(request);
      return replaced ?? response(request);
    });
    auth = DesktopAuthService(
      config: config,
      store: store,
      legacyStore: legacy,
      client: client,
      now: () => now,
    );
  }
  final FakeVault vault;
  final SecureSessionStore? legacy;
  final Future<http.Response?> Function(http.Request)? override;
  final requests = <http.Request>[];
  late final SecureSessionStore store;
  late final MockClient client;
  late final DesktopAuthService auth;
  Set<String> permissions = {
    'org.read',
    'settings.read',
    'production.read',
    'production.update',
  };
  bool inactiveProfile = false;
  bool inactiveOrg = false;
  bool wrongOrg = false;
  bool emptyRoles = false;
  bool emptyGrants = false;
  bool emptyBranches = false;
  bool wrongBranchMembership = false;

  http.Response response(http.Request request) {
    Object value;
    switch (request.url.path) {
      case '/auth/v1/token':
        value = {
          'access_token': 'synthetic-access-secret',
          'refresh_token': 'synthetic-refresh-secret',
          'expires_at':
              now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
          'token_type': 'bearer',
        };
      case '/auth/v1/user':
        value = {'id': profileId};
      case '/auth/v1/logout':
        return http.Response('', 204);
      case '/rest/v1/profiles':
        value = [
          {
            'id': profileId,
            'organization_id': orgId,
            'display_name': 'Mock Operator',
            'all_branches': false,
            'status': inactiveProfile ? 'disabled' : 'active',
            'deleted_at': null,
          },
        ];
      case '/rest/v1/organizations':
        value = [
          {
            'id': orgId,
            'status': inactiveOrg ? 'suspended' : 'active',
            'deleted_at': null,
          },
        ];
      case '/rest/v1/profile_roles':
        value = emptyRoles
            ? []
            : [
                {
                  'profile_id': profileId,
                  'organization_id': wrongOrg ? branchId : orgId,
                  'role_id': roleId,
                  'roles': {
                    'id': roleId,
                    'organization_id': orgId,
                    'code': 'kitchen',
                  },
                },
              ];
      case '/rest/v1/role_permissions':
        value = emptyGrants
            ? []
            : [
                for (var i = 0; i < permissions.length; i++)
                  {
                    'role_id': roleId,
                    'permission_id':
                        '55555555-5555-4555-8555-${(i + 1).toString().padLeft(12, '0')}',
                    'scope': 'branch',
                    'permissions': {
                      'id':
                          '55555555-5555-4555-8555-${(i + 1).toString().padLeft(12, '0')}',
                      'code': permissions.elementAt(i),
                    },
                  },
              ];
      case '/rest/v1/profile_branches':
        value = [
          {
            'profile_id': profileId,
            'organization_id': orgId,
            'branch_id': wrongBranchMembership ? roleId : branchId,
          },
        ];
      case '/rest/v1/branches':
        value = emptyBranches
            ? []
            : [
                {
                  'id': branchId,
                  'organization_id': orgId,
                  'status': 'active',
                  'deleted_at': null,
                },
              ];
      case '/rest/v1/terminals':
        value = [
          {
            'id': terminalId,
            'organization_id': orgId,
            'branch_id': branchId,
            'status': 'active',
            'revoked_at': null,
          },
        ];
      case '/rest/v1/warehouses':
        value = [
          {
            'id': warehouseId,
            'organization_id': orgId,
            'branch_id': branchId,
            'status': 'active',
            'deleted_at': null,
          },
        ];
      case '/rest/v1/cash_registers':
        value = [
          {
            'id': cashId,
            'organization_id': orgId,
            'branch_id': branchId,
            'status': 'active',
            'deleted_at': null,
          },
        ];
      default:
        throw StateError('Unexpected mock route: ${request.url.path}');
    }
    return http.Response(
      jsonEncode(value),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  Future<void> login() => auth.signIn(
    email: 'mock@example.invalid',
    password: 'synthetic-password-secret',
  );
  Future<void> seed({bool expired = false, bool refresh = true}) => store.save(
    SupabaseSession(
      accessToken: 'stored-access-secret',
      refreshToken: refresh ? 'stored-refresh-secret' : null,
      expiresAt: now.add(Duration(minutes: expired ? -1 : 30)),
      tokenType: 'bearer',
    ),
  );
  void dispose() {
    auth.dispose();
    client.close();
  }
}

Matcher authFailure(DesktopAuthError kind) =>
    isA<DesktopAuthException>().having((error) => error.kind, 'kind', kind);

void main() {
  test(
    'password login verifies user and RLS authorization before saving',
    () async {
      final f = Fixture();
      addTearDown(f.dispose);
      await f.login();
      expect(f.auth.status, DesktopAuthStatus.authorized);
      expect(f.auth.authorization!.profileId, profileId);
      expect(f.auth.authorization!.permissions, f.permissions);
      expect(f.auth.authorization!.branchIds, {branchId});
      expect(f.auth.authorization!.roleCodes, {'kitchen'});
      final body = jsonDecode(f.requests.first.body);
      expect(body['email'], 'mock@example.invalid');
      expect(f.requests.first.url.queryParameters['grant_type'], 'password');
      expect(f.requests.first.headers.containsKey('Authorization'), isFalse);
      expect(f.vault.values.keys, [DesktopAuthService.vaultKey(config)]);
      expect((await f.store.load())!.refreshToken, 'synthetic-refresh-secret');
      expect(await f.auth.accessToken(), 'synthetic-access-secret');
      expect(
        f.requests.where((r) => r.url.path == '/auth/v1/user'),
        hasLength(2),
      );
    },
  );

  test('bad credentials are sanitized and never persisted', () async {
    final f = Fixture(
      override: (r) async => http.Response(
        'synthetic-password-secret synthetic-access-secret',
        400,
      ),
    );
    addTearDown(f.dispose);
    await expectLater(
      f.login(),
      throwsA(authFailure(DesktopAuthError.credentials)),
    );
    expect(f.auth.message, 'Correo o contraseña incorrectos.');
    expect(f.vault.values, isEmpty);
    expect(
      const DesktopAuthException(DesktopAuthError.credentials).toString(),
      isNot(contains('secret')),
    );
  });

  for (final condition in [
    'profile',
    'org',
    'roles',
    'grants',
    'mismatch',
    'branches',
    'membership',
    'org-permission',
  ]) {
    test('fails closed for $condition', () async {
      final f = Fixture();
      addTearDown(f.dispose);
      switch (condition) {
        case 'profile':
          f.inactiveProfile = true;
        case 'org':
          f.inactiveOrg = true;
        case 'roles':
          f.emptyRoles = true;
        case 'grants':
          f.emptyGrants = true;
        case 'mismatch':
          f.wrongOrg = true;
        case 'branches':
          f.emptyBranches = true;
        case 'membership':
          f.wrongBranchMembership = true;
        case 'org-permission':
          f.permissions.remove('org.read');
      }
      await expectLater(
        f.login(),
        throwsA(authFailure(DesktopAuthError.forbidden)),
      );
      expect(f.auth.authorization, isNull);
      expect(f.vault.values, isEmpty);
    });
  }

  test(
    'refresh is serialized and rotates session before verification',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final f = Fixture(
        override: (r) async {
          if (r.url.path == '/auth/v1/token') {
            started.complete();
            await release.future;
          }
          return null;
        },
      );
      addTearDown(f.dispose);
      await f.seed(expired: true);
      final first = f.auth.restore();
      await started.future;
      final second = f.auth.restore();
      final token = f.auth.accessToken();
      expect(identical(first, second), isTrue);
      release.complete();
      await Future.wait([first, second]);
      expect(await token, 'synthetic-access-secret');
      expect(
        f.requests.where((r) => r.url.path == '/auth/v1/token'),
        hasLength(1),
      );
      expect(
        f.requests.first.url.queryParameters['grant_type'],
        'refresh_token',
      );
      expect(jsonDecode(f.requests.first.body), {
        'refresh_token': 'stored-refresh-secret',
      });
      expect((await f.store.load())!.accessToken, 'synthetic-access-secret');
    },
  );

  test(
    'valid stored token still requires user and permission verification',
    () async {
      final f = Fixture();
      addTearDown(f.dispose);
      await f.seed();
      await f.auth.restore();
      expect(f.auth.authorization, isNotNull);
      expect(f.requests.first.url.path, '/auth/v1/user');
      expect(f.requests.any((r) => r.url.path == '/auth/v1/token'), isFalse);
    },
  );

  test('expired legacy access-only session requires real login, not a fake refresh', () async {
    final f = Fixture();
    addTearDown(f.dispose);
    await f.seed(expired: true, refresh: false);
    await expectLater(
      f.auth.restore(),
      throwsA(authFailure(DesktopAuthError.invalidSession)),
    );
    expect(f.requests, isEmpty);
    expect(f.vault.values, isEmpty);
  });

  for (final endpoint in ['/auth/v1/token', '/auth/v1/user']) {
    test('invalid session at $endpoint clears the vault', () async {
      final f = Fixture(
        override: (r) async => r.url.path == endpoint
            ? http.Response('echo-access-secret', 401)
            : null,
      );
      addTearDown(f.dispose);
      await f.seed(expired: endpoint.endsWith('token'));
      await expectLater(
        f.auth.restore(),
        throwsA(authFailure(DesktopAuthError.invalidSession)),
      );
      expect(f.vault.values, isEmpty);
      expect(f.auth.message, isNot(contains('echo')));
    });
  }

  for (final mode in ['network', 'server', 'rate-limit']) {
    test(
      '$mode failure preserves recoverable secure session and disables access',
      () async {
        final f = Fixture(
          override: (r) async {
            if (mode == 'network') {
              throw http.ClientException('synthetic-access-secret');
            }
            return http.Response(
              'synthetic-access-secret',
              mode == 'server' ? 503 : 429,
            );
          },
        );
        addTearDown(f.dispose);
        await f.seed(expired: true);
        final before = Map.of(f.vault.values);
        await expectLater(
          f.auth.restore(),
          throwsA(authFailure(DesktopAuthError.offline)),
        );
        expect(f.auth.status, DesktopAuthStatus.offline);
        expect(f.auth.authorization, isNull);
        expect(f.vault.values, before);
        expect(await f.auth.accessToken(), isNull);
        expect(f.auth.message, isNot(contains('synthetic')));
      },
    );
  }

  test('redirect never follows or forwards credentials', () async {
    final f = Fixture(
      override: (r) async => http.Response(
        'echo-password-secret',
        302,
        headers: {'location': 'https://attacker.invalid'},
      ),
    );
    addTearDown(f.dispose);
    await expectLater(
      f.login(),
      throwsA(authFailure(DesktopAuthError.response)),
    );
    expect(f.requests, hasLength(1));
    expect(f.auth.message, isNot(contains('echo')));
  });

  test('malformed vault is cleared, unavailable vault is not erased', () async {
    final f = Fixture();
    addTearDown(f.dispose);
    f.vault.values[f.store.vaultKey] = '{broken-access-secret';
    await expectLater(
      f.auth.restore(),
      throwsA(authFailure(DesktopAuthError.invalidSession)),
    );
    expect(f.vault.values, isEmpty);
    await f.seed();
    f.vault.failRead = true;
    await expectLater(
      f.auth.restore(),
      throwsA(authFailure(DesktopAuthError.storage)),
    );
    expect(f.vault.values, isNotEmpty);
    expect(f.requests, isEmpty);
  });

  test('vault write failure never enables authorization', () async {
    final f = Fixture();
    addTearDown(f.dispose);
    f.vault.failWrite = true;
    await expectLater(
      f.login(),
      throwsA(authFailure(DesktopAuthError.storage)),
    );
    expect(f.auth.authorization, isNull);
    expect(f.vault.values, isEmpty);
    expect(f.auth.message, isNot(contains('secret')));
  });

  test(
    'logout without restore revokes the bound stored session before erasing it',
    () async {
      final f = Fixture();
      addTearDown(f.dispose);
      await f.seed();
      await f.auth.signOut();
      expect(f.requests, hasLength(1));
      expect(f.requests.single.url.path, '/auth/v1/logout');
      expect(
        f.requests.single.headers['Authorization'],
        'Bearer stored-access-secret',
      );
      expect(f.vault.values, isEmpty);
    },
  );

  for (final resource in ['terminals', 'warehouses', 'cash_registers']) {
    test('inconsistent $resource organization fails closed', () async {
      final f = Fixture(
        override: (r) async => r.url.path == '/rest/v1/$resource'
            ? http.Response(
                jsonEncode([
                  {
                    'id': terminalId,
                    'organization_id': branchId,
                    'branch_id': branchId,
                    'status': 'active',
                    'revoked_at': null,
                    'deleted_at': null,
                  },
                ]),
                200,
              )
            : null,
      );
      addTearDown(f.dispose);
      await expectLater(
        f.login(),
        throwsA(authFailure(DesktopAuthError.forbidden)),
      );
      expect(f.auth.authorization, isNull);
      expect(f.vault.values, isEmpty);
    });
  }

  test('logout clears locally even when backend fails', () async {
    final f = Fixture(
      override: (r) async => r.url.path.endsWith('logout')
          ? http.Response('access-secret', 503)
          : null,
    );
    addTearDown(f.dispose);
    await f.login();
    await f.auth.signOut();
    expect(f.vault.values, isEmpty);
    expect(f.auth.authorization, isNull);
    expect(f.auth.status, DesktopAuthStatus.signedOut);
    expect(f.auth.message, contains('No se pudo confirmar'));
    expect(f.auth.message, isNot(contains('secret')));
    expect(f.requests.last.url.queryParameters['scope'], 'local');
    expect(
      f.requests.last.headers['Authorization'],
      'Bearer synthetic-access-secret',
    );
  });

  test('logout vault failure is visible and access stays closed', () async {
    final f = Fixture();
    addTearDown(f.dispose);
    await f.login();
    f.vault.failDelete = true;
    await f.auth.signOut();
    expect(f.auth.authorization, isNull);
    expect(f.auth.status, DesktopAuthStatus.error);
    expect(f.auth.message, contains('no se pudo borrar'));
    await expectLater(
      f.auth.restore(),
      throwsA(authFailure(DesktopAuthError.storage)),
    );
    expect(f.auth.authorization, isNull);
    f.vault.failDelete = false;
    await f.auth.signOut();
    expect(f.vault.values, isEmpty);
  });

  test('logout during late login cannot re-enable or persist and revokes candidate', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final f = Fixture(
      override: (r) async {
        if (r.url.path == '/auth/v1/token') {
          started.complete();
          await release.future;
        }
        return null;
      },
    );
    addTearDown(f.dispose);
    final login = f.login();
    final rejected = expectLater(
      login,
      throwsA(authFailure(DesktopAuthError.cancelled)),
    );
    await started.future;
    final logout = f.auth.signOut();
    expect(f.auth.authorization, isNull);
    release.complete();
    await logout;
    await rejected;
    expect(f.vault.values, isEmpty);
    expect(f.auth.status, DesktopAuthStatus.signedOut);
    expect(f.requests.map((r) => r.url.path), [
      '/auth/v1/token',
      '/auth/v1/logout',
    ]);
  });

  test('logout waits for an in-flight vault save then erases it', () async {
    final vault = FakeVault()
      ..writeGate = Completer<void>()
      ..writeStarted = Completer<void>();
    final f = Fixture(vault: vault);
    addTearDown(f.dispose);
    final login = f.login();
    final rejected = expectLater(
      login,
      throwsA(authFailure(DesktopAuthError.cancelled)),
    );
    await vault.writeStarted!.future;
    final logout = f.auth.signOut();
    vault.writeGate!.complete();
    await logout;
    await rejected;
    expect(vault.values, isEmpty);
    expect(f.auth.authorization, isNull);
  });

  test('environment vault isolation rejects unscoped store', () {
    final vault = FakeVault();
    expect(
      () => DesktopAuthService(
        config: config,
        store: SecureSessionStore(vault: vault),
        client: MockClient((_) async => http.Response('', 500)),
      ),
      throwsArgumentError,
    );
    final production = SupabaseConfig(
      url: 'https://sqgjtcfjkoolpcoyyqph.supabase.co',
      anonKey: 'sb_publishable_synthetic',
      environment: SupabaseEnvironment.production,
    );
    expect(
      DesktopAuthService.vaultKey(config),
      isNot(DesktopAuthService.vaultKey(production)),
    );
  });

  test('legacy issuer mismatch is ignored without forwarding or destroying another environment', () async {
    final vault = FakeVault();
    final legacy = SecureSessionStore(vault: vault);
    final claims = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'iss': 'https://other.invalid/auth/v1',
              'exp':
                  now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                  1000,
            }),
          ),
        )
        .replaceAll('=', '');
    await legacy.save(SupabaseSession(accessToken: 'header.$claims.signature'));
    final f = Fixture(vault: vault, legacy: legacy);
    addTearDown(f.dispose);
    await f.auth.restore();
    expect(f.auth.status, DesktopAuthStatus.signedOut);
    expect(f.requests, isEmpty);
    expect(await legacy.load(), isNotNull);
  });

  test(
    'matching access-only legacy token is preserved without authorization',
    () async {
      final vault = FakeVault();
      final legacy = SecureSessionStore(vault: vault);
      final claims = base64Url
          .encode(
            utf8.encode(
              jsonEncode({
                'iss': '${config.baseUrl}/auth/v1',
                'exp':
                    now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                    1000,
              }),
            ),
          )
          .replaceAll('=', '');
      await legacy.save(
        SupabaseSession(accessToken: 'header.$claims.signature'),
      );
      final f = Fixture(vault: vault, legacy: legacy);
      addTearDown(f.dispose);
      await f.auth.restore();
      expect(f.auth.status, DesktopAuthStatus.signedOut);
      expect(f.auth.authorization, isNull);
      expect(await legacy.load(), isNotNull);
      expect(await f.store.load(), isNull);
      expect(f.requests, isEmpty);
    },
  );

  test('renewable legacy session is verified and migrated securely', () async {
    final vault = FakeVault();
    final legacy = SecureSessionStore(vault: vault);
    final claims = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'iss': '${config.baseUrl}/auth/v1',
              'exp':
                  now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                  1000,
            }),
          ),
        )
        .replaceAll('=', '');
    await legacy.save(
      SupabaseSession(
        accessToken: 'header.$claims.signature',
        refreshToken: 'synthetic-legacy-refresh',
      ),
    );
    final f = Fixture(vault: vault, legacy: legacy);
    addTearDown(f.dispose);
    await f.auth.restore();
    expect(f.auth.authorization, isNotNull);
    expect(await legacy.load(), isNull);
    expect((await f.store.load())!.refreshToken, 'synthetic-legacy-refresh');
    expect(f.requests.first.url.path, '/auth/v1/user');
  });

  test('unexpired access-only scoped session requires real login', () async {
    final f = Fixture();
    addTearDown(f.dispose);
    await f.seed(refresh: false);
    await expectLater(
      f.auth.restore(),
      throwsA(authFailure(DesktopAuthError.invalidSession)),
    );
    expect(f.auth.authorization, isNull);
    expect(f.requests, isEmpty);
  });

  for (final allBranches in [false, true]) {
    test('empty memberships do not imply all branches: $allBranches', () async {
      final f = Fixture(
        override: (request) async {
          if (request.url.path == '/rest/v1/profiles') {
            return http.Response(
              jsonEncode([
                {
                  'id': profileId,
                  'organization_id': orgId,
                  'display_name': 'Mock Operator',
                  'status': 'active',
                  'deleted_at': null,
                  'all_branches': allBranches,
                },
              ]),
              200,
            );
          }
          if (request.url.path == '/rest/v1/profile_branches') {
            return http.Response('[]', 200);
          }
          return null;
        },
      );
      addTearDown(f.dispose);
      if (allBranches) {
        await f.login();
        expect(f.auth.authorization!.branchIds, {branchId});
      } else {
        await expectLater(
          f.login(),
          throwsA(authFailure(DesktopAuthError.forbidden)),
        );
        expect(f.auth.authorization, isNull);
      }
    });
  }

  test(
    'explicit all branches permits additional active organization branches',
    () async {
      final f = Fixture(
        override: (request) async {
          if (request.url.path == '/rest/v1/profiles') {
            return http.Response(
              jsonEncode([
                {
                  'id': profileId,
                  'organization_id': orgId,
                  'display_name': 'Mock Operator',
                  'status': 'active',
                  'deleted_at': null,
                  'all_branches': true,
                },
              ]),
              200,
            );
          }
          if (request.url.path == '/rest/v1/branches') {
            return http.Response(
              jsonEncode([
                for (final id in [branchId, roleId])
                  {
                    'id': id,
                    'organization_id': orgId,
                    'status': 'active',
                    'deleted_at': null,
                  },
              ]),
              200,
            );
          }
          return null;
        },
      );
      addTearDown(f.dispose);
      await f.login();
      expect(f.auth.authorization!.branchIds, {branchId, roleId});
    },
  );

  test('workspace mismatch and excessive local grants remain blocked without mutation', () async {
    final f = Fixture();
    addTearDown(f.dispose);
    await f.login();
    final database = await LocalDatabase.openInMemory();
    addTearDown(database.close);
    expect(
      remoteWorkspaceBlock(database, f.auth.authorization!),
      contains('IDs reales'),
    );
    database.createLocalWorkspace(
      const LocalWorkspaceInput(
        organizationId: orgId,
        organizationName: 'Mock',
        branchId: branchId,
        branchName: 'Mock',
        terminalId: 'mock-terminal',
        terminalName: 'Mock',
        profileId: profileId,
        profileName: 'Mock',
        profilePin: '1234',
        warehouseId: 'mock-warehouse',
        warehouseName: 'Mock',
        cashRegisterId: 'mock-register',
        cashRegisterName: 'Mock',
      ),
    );
    expect(
      remoteWorkspaceBlock(database, f.auth.authorization!),
      contains('exceden'),
    );
    expect(database.currentRoleCodes, ['admin']);
    expect(remoteRuntimeAllowed(database, f.auth), isFalse);
  });

  test(
    'refresh followed by offline authorization preserves the rotated token',
    () async {
      final f = Fixture(
        override: (r) async => r.url.path == '/rest/v1/profiles'
            ? http.Response('secret', 503)
            : null,
      );
      addTearDown(f.dispose);
      await f.seed(expired: true);
      await expectLater(
        f.auth.restore(),
        throwsA(authFailure(DesktopAuthError.offline)),
      );
      expect((await f.store.load())!.refreshToken, 'synthetic-refresh-secret');
      expect(f.auth.authorization, isNull);
    },
  );

  test('dispose during late login never saves or authorizes', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final f = Fixture(
      override: (r) async {
        started.complete();
        await release.future;
        return null;
      },
    );
    addTearDown(f.client.close);
    final result = f.login();
    final rejected = expectLater(
      result,
      throwsA(authFailure(DesktopAuthError.cancelled)),
    );
    await started.future;
    f.auth.dispose();
    release.complete();
    await rejected;
    expect(f.vault.values, isEmpty);
    expect(f.auth.authorization, isNull);
  });

  testWidgets(
    'verified matching workspace permits only granted modules and requires local PIN',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = await LocalDatabase.openInMemory();
      addTearDown(database.close);
      database.createLocalWorkspace(
        const LocalWorkspaceInput(
          organizationId: orgId,
          organizationName: 'Mock',
          branchId: branchId,
          branchName: 'Mock',
          terminalId: terminalId,
          terminalName: 'Mock',
          profileId: profileId,
          profileName: 'Mock',
          profilePin: '1234',
          warehouseId: warehouseId,
          warehouseName: 'Mock',
          cashRegisterId: cashId,
          cashRegisterName: 'Mock',
        ),
      );
      // Synthetic pre-provisioned fixture only: narrow the existing local grants.
      database.database.execute(
        "DELETE FROM role_permissions WHERE permission_id NOT IN (SELECT id FROM permissions WHERE code IN ('production.view', 'production.update'))",
      );
      final f = Fixture();
      addTearDown(f.client.close);
      await f.seed();
      var ready = 0;
      var stopped = 0;
      await tester.pumpWidget(
        AmalfiDesktopApp(
          database: database,
          auth: f.auth,
          onRemoteReady: () {
            ready++;
          },
          onRemoteStopped: () {
            stopped++;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Iniciar sesión local'), findsOneWidget);
      expect(find.textContaining('Cuenta remota verificada'), findsOneWidget);
      expect(find.text('Abrir entorno demo aislado'), findsNothing);
      expect(ready, 0);
      await tester.enterText(find.byType(TextField).first, '1234');
      await tester.tap(find.text('Entrar'));
      await tester.pumpAndSettle();
      expect(ready, 1);
      expect(remoteRuntimeAllowed(database, f.auth), isTrue);
      expect(find.text('Comandas'), findsWidgets);
      expect(find.text('POS / Venta'), findsNothing);
      expect(find.text('Dashboard'), findsNothing);
      await tester.tap(find.text('Cerrar sesión remota'));
      await tester.pumpAndSettle();
      expect(remoteRuntimeAllowed(database, f.auth), isFalse);
      expect(database.activeProfileSessionId, isNull);
      expect(stopped, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'configured clean install uses remote login then honest bootstrap block, with logout',
    (tester) async {
      final database = await LocalDatabase.openInMemory();
      addTearDown(database.close);
      final f = Fixture();
      addTearDown(f.client.close);
      await tester.pumpWidget(
        AmalfiDesktopApp(database: database, auth: f.auth),
      );
      await tester.pumpAndSettle();
      expect(find.text('Iniciar sesión Supabase'), findsOneWidget);
      expect(find.text('Configuración local inicial'), findsNothing);
      expect(find.text('Abrir demo aislada'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('remote-email')),
        'mock@example.invalid',
      );
      await tester.enterText(
        find.byKey(const ValueKey('remote-password')),
        'synthetic-password-secret',
      );
      await tester.tap(find.text('Entrar con cuenta remota'));
      await tester.pumpAndSettle();
      expect(find.textContaining('IDs reales'), findsOneWidget);
      expect(find.text('Dashboard'), findsNothing);
      expect(database.localWorkspace, isNull);
      await tester.tap(find.text('Cerrar sesión remota'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('remote-password')), findsOneWidget);
      expect(f.vault.values, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'offline restore is visible and never falls back to local PIN or demo',
    (tester) async {
      final database = await LocalDatabase.openInMemory();
      addTearDown(database.close);
      final f = Fixture(
        override: (r) async => throw http.ClientException('access-secret'),
      );
      addTearDown(f.client.close);
      await f.seed();
      await tester.pumpWidget(
        AmalfiDesktopApp(database: database, auth: f.auth),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Sin conexión.'), findsOneWidget);
      expect(find.text('Iniciar sesión local'), findsNothing);
      expect(f.vault.values, isNotEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
