import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'session_store.dart';
import 'supabase_config.dart';

enum DesktopAuthStatus {
  signedOut,
  loading,
  authorized,
  offline,
  error,
  signingOut,
}

enum DesktopAuthError {
  credentials,
  invalidSession,
  forbidden,
  response,
  offline,
  storage,
  cancelled,
}

class DesktopAuthException implements Exception {
  const DesktopAuthException(this.kind);
  final DesktopAuthError kind;

  String get message => switch (kind) {
    DesktopAuthError.credentials => 'Correo o contraseña incorrectos.',
    DesktopAuthError.invalidSession =>
      'La sesión ya no es válida. Inicia sesión nuevamente.',
    DesktopAuthError.forbidden => 'No hay un perfil, organización, sucursal y permisos activos verificables.',
    DesktopAuthError.response =>
      'El servidor no devolvió una autorización válida.',
    DesktopAuthError.offline => 'Sin conexión. La sesión segura se conserva; el acceso remoto está suspendido.',
    DesktopAuthError.storage =>
      'No se pudo acceder al almacén seguro. El acceso remoto está suspendido.',
    DesktopAuthError.cancelled => 'Operación cancelada.',
  };

  @override
  String toString() => 'DesktopAuthException(${kind.name})';
}

class DesktopAuthorization {
  DesktopAuthorization({
    required this.profileId,
    required this.displayName,
    required this.organizationId,
    required Set<String> branchIds,
    required Set<String> permissions,
    required Set<String> roleCodes,
    Map<String, String> terminalBranches = const {},
    Map<String, String> warehouseBranches = const {},
    Map<String, String> cashRegisterBranches = const {},
  }) : terminalBranches = Map.unmodifiable(terminalBranches),
       warehouseBranches = Map.unmodifiable(warehouseBranches),
       cashRegisterBranches = Map.unmodifiable(cashRegisterBranches),
       branchIds = Set.unmodifiable(branchIds),
       permissions = Set.unmodifiable(permissions),
       roleCodes = Set.unmodifiable(roleCodes);

  final String profileId;
  final String displayName;
  final String organizationId;
  final Set<String> branchIds;
  final Set<String> permissions;
  final Set<String> roleCodes;
  final Map<String, String> terminalBranches;
  final Map<String, String> warehouseBranches;
  final Map<String, String> cashRegisterBranches;

  bool matchesWorkspace({
    required String organizationId,
    required String branchId,
    required String profileId,
  }) =>
      this.organizationId == organizationId &&
      this.profileId == profileId &&
      branchIds.contains(branchId);
}

/// Auth REST + RLS reads only. The scoped vault is the only session authority.
class DesktopAuthService extends ChangeNotifier {
  DesktopAuthService({
    required this.config,
    required SecureSessionStore store,
    this.legacyStore,
    http.Client? client,
    DateTime Function()? now,
  }) : _store = store,
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _now = now ?? DateTime.now {
    if (store.vaultKey != vaultKey(config)) {
      throw ArgumentError('Auth requires an environment-scoped session vault');
    }
  }

  static String vaultKey(SupabaseConfig config) =>
      'supabase.session.v2.${config.environment.label}.${config.baseUrl.host}';

  final SupabaseConfig config;
  final SecureSessionStore _store;
  final SecureSessionStore? legacyStore;
  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _now;
  SupabaseSession? _session;
  String? _candidateToken;
  bool _usingLegacy = false;
  DesktopAuthorization? _authorization;
  DesktopAuthStatus _status = DesktopAuthStatus.signedOut;
  String? _message;
  Future<void>? _flight;
  Future<void>? _logoutFlight;
  Timer? _expiryTimer;
  int _generation = 0;
  bool _disposed = false;
  bool _logoutBlocked = false;

  DesktopAuthStatus get status => _status;
  String? get message => _message;
  DesktopAuthorization? get authorization =>
      _status == DesktopAuthStatus.authorized &&
          _session != null &&
          !_session!.isExpired(_now())
      ? _authorization
      : null;

  Future<void> signIn({required String email, required String password}) {
    if (_logoutBlocked) {
      return Future.error(const DesktopAuthException(DesktopAuthError.storage));
    }
    if (_flight != null || _logoutFlight != null || _disposed) {
      return Future.error(
        const DesktopAuthException(DesktopAuthError.cancelled),
      );
    }
    return _start(() async {
      if (email.trim().isEmpty || password.isEmpty) {
        throw const DesktopAuthException(DesktopAuthError.credentials);
      }
      final body = await _request(
        'POST',
        '/auth/v1/token',
        query: {'grant_type': 'password'},
        body: {'email': email.trim(), 'password': password},
        rejection: DesktopAuthError.credentials,
      );
      return _parseSession(body);
    });
  }

  Future<void> restore() => _refresh();

  /// Revalidates authorization as well as refreshing the token when necessary.
  Future<String?> accessToken() async {
    try {
      await _refresh();
      return authorization == null ? null : _session?.accessToken;
    } on DesktopAuthException {
      return null;
    }
  }

  Future<void> _refresh() {
    if (_logoutBlocked) {
      return Future.error(const DesktopAuthException(DesktopAuthError.storage));
    }
    if (_disposed || _logoutFlight != null) {
      return Future.error(
        const DesktopAuthException(DesktopAuthError.cancelled),
      );
    }
    return _flight ??
        _start(() async {
          var session = _session ?? await _store.load();
          if (session == null && legacyStore != null) {
            final legacy = await legacyStore!.load();
            // An unbound token may only be adopted after issuer/expiry checks and /user verification.
            if (legacy != null &&
                _legacyIssuerMatches(legacy.accessToken) &&
                legacy.refreshToken != null &&
                legacy.refreshToken!.trim().isNotEmpty) {
              _usingLegacy = true;
              session = _legacySession(legacy);
            }
          }
          if (session == null) return null;
          if (session.expiresAt == null ||
              session.refreshToken == null ||
              session.refreshToken!.trim().isEmpty) {
            throw const DesktopAuthException(DesktopAuthError.invalidSession);
          }
          if (!session.expiresAt!.isAfter(
            _now().toUtc().add(const Duration(seconds: 30)),
          )) {
            final refresh = session.refreshToken;
            if (refresh == null || refresh.isEmpty) {
              throw const DesktopAuthException(DesktopAuthError.invalidSession);
            }
            session = _parseSession(
              await _request(
                'POST',
                '/auth/v1/token',
                query: {'grant_type': 'refresh_token'},
                body: {'refresh_token': refresh},
              ),
            );
            // Persist rotation before later authorization reads can fail offline.
            _candidateToken = session.accessToken;
            await _store.save(session);
          }
          return session;
        });
  }

  Future<void> _start(Future<SupabaseSession?> Function() obtain) {
    final generation = _generation;
    final completion = Completer<void>();
    _flight = completion.future;
    _expiryTimer?.cancel();
    _setState(DesktopAuthStatus.loading);
    unawaited(() async {
      try {
        final session = await obtain();
        _candidateToken = session?.accessToken;
        _checkGeneration(generation);
        if (session == null) {
          _session = null;
          _authorization = null;
          _setState(DesktopAuthStatus.signedOut);
        } else {
          final user = await _request(
            'GET',
            '/auth/v1/user',
            token: session.accessToken,
          );
          final profileId = _id(_map(user)['id']);
          final authorization = await _loadAuthorization(
            session.accessToken,
            profileId,
          );
          _checkGeneration(generation);
          if (session.isExpired(_now())) {
            throw const DesktopAuthException(DesktopAuthError.invalidSession);
          }
          await _store.save(session);
          _checkGeneration(generation);
          if (_usingLegacy) {
            await legacyStore?.clear();
            _usingLegacy = false;
            _checkGeneration(generation);
          }
          _session = session;
          _authorization = authorization;
          _setState(DesktopAuthStatus.authorized);
          final delay =
              session.expiresAt!.difference(_now().toUtc()) -
              const Duration(seconds: 30);
          _expiryTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
            unawaited(restore().catchError((Object _) {}));
          });
        }
        completion.complete();
      } catch (error) {
        var safe = error is DesktopAuthException
            ? error
            : error is SessionStorageException
            ? DesktopAuthException(
                error.kind == SessionStorageErrorKind.corrupt
                    ? DesktopAuthError.invalidSession
                    : DesktopAuthError.storage,
              )
            : const DesktopAuthException(DesktopAuthError.response);
        if (!_disposed && generation == _generation) {
          _session = null;
          _authorization = null;
          if (safe.kind != DesktopAuthError.offline &&
              safe.kind != DesktopAuthError.storage) {
            try {
              await _store.clear();
              if (_usingLegacy) {
                await legacyStore?.clear();
                _usingLegacy = false;
              }
            } catch (_) {
              safe = const DesktopAuthException(DesktopAuthError.storage);
            }
          }
          if (!_disposed && generation == _generation) {
            _setState(
              safe.kind == DesktopAuthError.offline
                  ? DesktopAuthStatus.offline
                  : DesktopAuthStatus.error,
              safe.message,
            );
          }
        }
        completion.completeError(safe);
      } finally {
        if (generation == _generation) _candidateToken = null;
        if (identical(_flight, completion.future)) _flight = null;
      }
    }());
    return completion.future;
  }

  Future<void> signOut() {
    if (_logoutFlight != null) return _logoutFlight!;
    if (_disposed) return Future.value();
    final pending = _flight;
    final token = _session?.accessToken;
    _logoutBlocked = true;
    _generation++;
    _expiryTimer?.cancel();
    _session = null;
    _authorization = null;
    _setState(DesktopAuthStatus.signingOut);
    final completion = Completer<void>();
    _logoutFlight = completion.future;
    unawaited(() async {
      var cleared = true;
      var revoked = true;
      if (pending != null) {
        try {
          await pending;
        } catch (_) {}
      }
      var revokeToken = _candidateToken ?? token;
      if (revokeToken == null) {
        try {
          revokeToken = (await _store.load())?.accessToken;
        } catch (_) {
          revoked = false;
        }
      }
      try {
        await _store.clear();
      } catch (_) {
        cleared = false;
      }
      // Also clear a matching legacy source, never another project's session.
      if (legacyStore != null) {
        try {
          final legacy = await legacyStore!.load();
          if (legacy != null && _legacyIssuerMatches(legacy.accessToken)) {
            revokeToken ??= legacy.accessToken;
            await legacyStore!.clear();
          }
        } catch (_) {
          cleared = false;
        }
      }
      _candidateToken = null;
      _usingLegacy = false;
      if (revokeToken != null) {
        try {
          await _request(
            'POST',
            '/auth/v1/logout',
            query: {'scope': 'local'},
            token: revokeToken,
          );
        } catch (_) {
          revoked = false;
        }
      }
      _logoutBlocked = !cleared;
      if (!_disposed) {
        _setState(
          cleared ? DesktopAuthStatus.signedOut : DesktopAuthStatus.error,
          !cleared
              ? 'Acceso cerrado, pero no se pudo borrar la sesión del almacén seguro. Reintenta cerrar sesión.'
              : !revoked
              ? 'Sesión borrada en este equipo. No se pudo confirmar el cierre remoto.'
              : null,
        );
      }
      _logoutFlight = null;
      completion.complete();
    }());
    return completion.future;
  }

  Future<DesktopAuthorization> _loadAuthorization(
    String token,
    String profileId,
  ) async {
    final profile = _single(
      await _rows('profiles', token, {
        'select':
            'id,organization_id,display_name,status,deleted_at,all_branches',
        'id': 'eq.$profileId',
      }),
    );
    if (_id(profile['id']) != profileId ||
        !_active(profile) ||
        profile['all_branches'] is! bool) {
      _forbidden();
    }
    final allBranches = profile['all_branches'] == true;
    final organizationId = _id(profile['organization_id']);
    final organization = _single(
      await _rows('organizations', token, {
        'select': 'id,status,deleted_at',
        'id': 'eq.$organizationId',
      }),
    );
    if (_id(organization['id']) != organizationId || !_active(organization)) {
      _forbidden();
    }
    final assignments = await _rows('profile_roles', token, {
      'select': 'profile_id,organization_id,role_id,roles!inner(id,organization_id,code)',
      'profile_id': 'eq.$profileId',
      'organization_id': 'eq.$organizationId',
    });
    final roles = <String>{};
    final roleCodes = <String>{};
    for (final row in assignments) {
      final role = _map(row['roles']);
      final roleId = _id(row['role_id']);
      if (_id(row['profile_id']) != profileId ||
          _id(row['organization_id']) != organizationId ||
          _id(role['id']) != roleId ||
          _id(role['organization_id']) != organizationId ||
          !roles.add(roleId)) {
        _forbidden();
      }
      roleCodes.add(_text(role['code']));
    }
    if (roles.isEmpty) _forbidden();
    final grants = await _rows('role_permissions', token, {
      'select': 'role_id,permission_id,scope,permissions!inner(id,code)',
      'role_id': 'in.(${roles.join(',')})',
    });
    final permissions = <String>{};
    final grantedRoles = <String>{};
    final seenGrants = <String>{};
    for (final row in grants) {
      final roleId = _id(row['role_id']);
      final permissionId = _id(row['permission_id']);
      final permission = _map(row['permissions']);
      if (!roles.contains(roleId) ||
          _id(permission['id']) != permissionId ||
          !{'organization', 'branch'}.contains(row['scope']) ||
          !seenGrants.add('$roleId/$permissionId')) {
        _forbidden();
      }
      permissions.add(_text(permission['code']));
      grantedRoles.add(roleId);
    }
    if (grantedRoles.length != roles.length ||
        !permissions.contains('org.read')) {
      _forbidden();
    }
    final memberships = await _rows('profile_branches', token, {
      'select': 'profile_id,organization_id,branch_id',
      'profile_id': 'eq.$profileId',
      'organization_id': 'eq.$organizationId',
    });
    final restricted = <String>{};
    for (final row in memberships) {
      if (_id(row['profile_id']) != profileId ||
          _id(row['organization_id']) != organizationId ||
          !restricted.add(_id(row['branch_id']))) {
        _forbidden();
      }
    }
    final branches = await _rows('branches', token, {
      'select': 'id,organization_id,status,deleted_at',
      'organization_id': 'eq.$organizationId',
      'status': 'eq.active',
      'deleted_at': 'is.null',
    });
    final branchIds = <String>{};
    for (final row in branches) {
      final id = _id(row['id']);
      if (_id(row['organization_id']) != organizationId ||
          !_active(row) ||
          (!allBranches && !restricted.contains(id)) ||
          !branchIds.add(id)) {
        _forbidden();
      }
    }
    if (branchIds.isEmpty ||
        (!allBranches && !branchIds.containsAll(restricted))) {
      _forbidden();
    }
    final terminalBranches = await _resourceBranches(
      'terminals',
      token,
      organizationId,
      branchIds,
    );
    final warehouseBranches = await _resourceBranches(
      'warehouses',
      token,
      organizationId,
      branchIds,
    );
    final cashRegisterBranches = await _resourceBranches(
      'cash_registers',
      token,
      organizationId,
      branchIds,
    );
    return DesktopAuthorization(
      terminalBranches: terminalBranches,
      warehouseBranches: warehouseBranches,
      cashRegisterBranches: cashRegisterBranches,
      profileId: profileId,
      displayName: _text(profile['display_name']),
      organizationId: organizationId,
      branchIds: branchIds,
      permissions: permissions,
      roleCodes: roleCodes,
    );
  }

  Future<Map<String, String>> _resourceBranches(
    String table,
    String token,
    String organizationId,
    Set<String> branchIds,
  ) async {
    final terminal = table == 'terminals';
    final rows = await _rows(table, token, {
      'select': terminal
          ? 'id,organization_id,branch_id,status,revoked_at'
          : 'id,organization_id,branch_id,status,deleted_at',
      'organization_id': 'eq.$organizationId',
      'status': 'eq.active',
      terminal ? 'revoked_at' : 'deleted_at': 'is.null',
    });
    final bindings = <String, String>{};
    for (final row in rows) {
      final id = _id(row['id']);
      final branchId = _id(row['branch_id']);
      final timestamp = terminal ? 'revoked_at' : 'deleted_at';
      if (_id(row['organization_id']) != organizationId ||
          !branchIds.contains(branchId) ||
          row['status'] != 'active' ||
          !row.containsKey(timestamp) ||
          row[timestamp] != null ||
          bindings.containsKey(id)) {
        _forbidden();
      }
      bindings[id] = branchId;
    }
    return bindings;
  }

  Future<List<Map<String, dynamic>>> _rows(
    String table,
    String token,
    Map<String, String> query,
  ) async {
    final value = await _request(
      'GET',
      '/rest/v1/$table',
      token: token,
      query: {...query, 'limit': '1001'},
    );
    if (value is! List || value.length > 1000) _forbidden();
    return value.map(_map).toList();
  }

  Future<Object?> _request(
    String method,
    String path, {
    String? token,
    Map<String, String>? query,
    Map<String, dynamic>? body,
    DesktopAuthError rejection = DesktopAuthError.invalidSession,
  }) async {
    if (_disposed ||
        (_status == DesktopAuthStatus.signingOut &&
            path != '/auth/v1/logout')) {
      throw const DesktopAuthException(DesktopAuthError.cancelled);
    }
    final generation = _generation;
    final request =
        http.Request(
            method,
            config.baseUrl.replace(path: path, queryParameters: query),
          )
          ..followRedirects = false
          ..headers.addAll({
            'apikey': config.anonKey,
            'Accept': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          });
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await (() async => http.Response.fromStream(
        await _client.send(request),
      ))().timeout(config.timeout);
    } catch (_) {
      throw const DesktopAuthException(DesktopAuthError.offline);
    }
    if (generation != _generation &&
        !_disposed &&
        path == '/auth/v1/token' &&
        response.statusCode == 200) {
      try {
        _candidateToken = _text(
          _map(jsonDecode(response.body))['access_token'],
        );
      } catch (_) {}
    }
    if (path != '/auth/v1/logout') _checkGeneration(generation);
    if (response.statusCode == 429 || response.statusCode >= 500) {
      throw const DesktopAuthException(DesktopAuthError.offline);
    }
    if (response.statusCode == 400 || response.statusCode == 401) {
      throw DesktopAuthException(rejection);
    }
    if (response.statusCode == 403) {
      throw const DesktopAuthException(DesktopAuthError.forbidden);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const DesktopAuthException(DesktopAuthError.response);
    }
    if (path == '/auth/v1/logout') return null;
    try {
      return jsonDecode(response.body);
    } catch (_) {
      throw const DesktopAuthException(DesktopAuthError.response);
    }
  }

  SupabaseSession _parseSession(Object? value) {
    final row = _map(value);
    final access = _text(row['access_token']);
    final refresh = _text(row['refresh_token']);
    if (row['token_type'] != 'bearer') {
      throw const DesktopAuthException(DesktopAuthError.response);
    }
    final expiry = row['expires_at'];
    final duration = row['expires_in'];
    final DateTime expiresAt;
    if (expiry is int && expiry > 0 && expiry < 253402300800) {
      expiresAt = DateTime.fromMillisecondsSinceEpoch(
        expiry * 1000,
        isUtc: true,
      );
    } else if (duration is int && duration > 30 && duration <= 86400) {
      expiresAt = _now().toUtc().add(Duration(seconds: duration));
    } else {
      throw const DesktopAuthException(DesktopAuthError.response);
    }
    if (!expiresAt.isAfter(_now().toUtc().add(const Duration(seconds: 30)))) {
      throw const DesktopAuthException(DesktopAuthError.invalidSession);
    }
    return SupabaseSession(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: expiresAt,
      tokenType: 'bearer',
    );
  }

  Map<String, dynamic>? _legacyClaims(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      return _map(
        jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  bool _legacyIssuerMatches(String token) =>
      _legacyClaims(token)?['iss'] == '${config.baseUrl}/auth/v1';

  SupabaseSession _legacySession(SupabaseSession session) {
    final exp = _legacyClaims(session.accessToken)?['exp'];
    if (exp is! int || exp <= 0 || exp >= 253402300800) {
      throw const DesktopAuthException(DesktopAuthError.invalidSession);
    }
    return SupabaseSession(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true),
      tokenType: 'bearer',
    );
  }

  static bool _active(Map<String, dynamic> row) =>
      row['status'] == 'active' &&
      row.containsKey('deleted_at') &&
      row['deleted_at'] == null;
  static Map<String, dynamic> _map(Object? value) {
    if (value is! Map<String, dynamic>) _forbidden();
    return value;
  }

  static Map<String, dynamic> _single(List<Map<String, dynamic>> rows) {
    if (rows.length != 1) _forbidden();
    return rows.single;
  }

  static String _text(Object? value) {
    if (value is! String ||
        value.trim().isEmpty ||
        value != value.trim() ||
        RegExp(r'[\r\n]').hasMatch(value)) {
      _forbidden();
    }
    return value;
  }

  static String _id(Object? value) {
    final id = _text(value);
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(id)) {
      _forbidden();
    }
    return id;
  }

  static Never _forbidden() =>
      throw const DesktopAuthException(DesktopAuthError.forbidden);
  void _checkGeneration(int generation) {
    if (_disposed || generation != _generation) {
      throw const DesktopAuthException(DesktopAuthError.cancelled);
    }
  }

  void _setState(DesktopAuthStatus status, [String? message]) {
    if (_disposed) return;
    _status = status;
    _message = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _expiryTimer?.cancel();
    if (_ownsClient) _client.close();
    super.dispose();
  }
}
