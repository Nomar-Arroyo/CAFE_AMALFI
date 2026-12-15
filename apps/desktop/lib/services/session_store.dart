import 'dart:convert';

/// Raw, OS-backed key/value store used by [SecureSessionStore].
///
/// Implementations must protect values with a platform mechanism (Windows
/// Credential Manager on desktop). Business code only depends on this
/// interface so it never talks to a plugin or FFI binding directly.
abstract interface class SessionVault {
  Future<void> write(String key, String value);
  Future<String?> read(String key);
  Future<void> delete(String key);
}

/// Failure categories for session storage.
///
/// The category is safe to log; it never contains token material.
enum SessionStorageErrorKind { unavailable, read, write, delete, corrupt, tooLarge }

/// Typed session-storage failure.
///
/// [toString] never prints the raw cause: it reduces it to a technical label
/// (a Win32/errno code or the cause's runtime type). Session values, blobs and
/// serialized JSON are therefore impossible to leak through an exception log.
class SessionStorageException implements Exception {
  const SessionStorageException(this.kind, [this.cause]);

  final SessionStorageErrorKind kind;
  final Object? cause;

  /// Safe diagnostic label for [cause].
  ///
  /// Only integer codes and type names are emitted. String causes keep their
  /// message out of the result because they could contain token material.
  static String? _describeCause(Object? cause) {
    if (cause == null) return null;
    if (cause is int) return 'code=$cause';
    if (cause is SessionStorageException) {
      return 'cause=SessionStorageException(${cause.kind.name})';
    }
    return 'cause=${cause.runtimeType}';
  }

  @override
  String toString() {
    final description = _describeCause(cause);
    final suffix = description == null ? '' : ', $description';
    return 'SessionStorageException(${kind.name}$suffix)';
  }
}

/// Minimal Supabase session persisted by the desktop app.
///
/// Phase 2 only prepares storage: no login or token refresh is implemented
/// here yet. A legacy migration may create a session with only an access token.
class SupabaseSession {
  const SupabaseSession({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.tokenType,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? tokenType;

  bool get isEmpty => accessToken.trim().isEmpty;

  bool isExpired(DateTime now) {
    final expiry = expiresAt;
    return expiry != null && !expiry.isAfter(now.toUtc());
  }

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        if (refreshToken != null) 'refresh_token': refreshToken,
        if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
        if (tokenType != null) 'token_type': tokenType,
      };

  /// Returns `null` when [value] is not a well-formed session.
  static SupabaseSession? fromJson(Object? value) {
    if (value is! Map) return null;
    final accessToken = value['access_token'];
    if (accessToken is! String || accessToken.trim().isEmpty) return null;

    final refreshToken = value['refresh_token'];
    if (refreshToken != null && refreshToken is! String) return null;

    final tokenType = value['token_type'];
    if (tokenType != null && tokenType is! String) return null;

    final rawExpiry = value['expires_at'];
    DateTime? expiresAt;
    if (rawExpiry != null) {
      if (rawExpiry is! String) return null;
      expiresAt = DateTime.tryParse(rawExpiry);
      if (expiresAt == null) return null;
    }

    return SupabaseSession(
      accessToken: accessToken,
      refreshToken: refreshToken as String?,
      expiresAt: expiresAt,
      tokenType: tokenType as String?,
    );
  }
}

/// Outcome of migrating the legacy SQLite session (if any).
enum LegacyMigrationStatus {
  /// There was no legacy session; nothing to do.
  noLegacySession,

  /// The session is now protected and the legacy copy was removed.
  migrated,

  /// The secure copy is valid but the legacy row could not be removed.
  retryPending,

  /// A different secure session already exists; the legacy copy was kept.
  conflict,

  /// Migration failed before the secure copy could be verified.
  failed,
}

class LegacyMigrationResult {
  const LegacyMigrationResult(this.status, {this.error});

  final LegacyMigrationStatus status;
  final SessionStorageException? error;

  bool get isSecureCopyAvailable =>
      status == LegacyMigrationStatus.migrated ||
      status == LegacyMigrationStatus.retryPending ||
      status == LegacyMigrationStatus.conflict;
}

/// Secure session persistence with a safe, one-way legacy migration.
///
/// The store never reads tokens from SQLite by itself: the legacy read/delete
/// callables are supplied by the caller, which keeps this class independent of
/// `data_local` and easy to test with a fake [SessionVault].
class SecureSessionStore {
  SecureSessionStore({
    required SessionVault vault,
    this.vaultKey = 'supabase.session.v1',
    // Named parameters cannot be private, so `this._vault` is not an option.
    // ignore: prefer_initializing_formals
  }) : _vault = vault;

  final SessionVault _vault;
  final String vaultKey;

  /// Reads and validates the stored session.
  ///
  /// Throws [SessionStorageException] on storage or decoding failures. It never
  /// falls back to any other storage.
  Future<SupabaseSession?> load() async {
    final String? raw;
    try {
      raw = await _vault.read(vaultKey);
    } on SessionStorageException {
      rethrow;
    } catch (error) {
      throw SessionStorageException(SessionStorageErrorKind.read, error);
    }
    if (raw == null || raw.trim().isEmpty) return null;

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (error) {
      throw SessionStorageException(SessionStorageErrorKind.corrupt, error);
    }
    final session = SupabaseSession.fromJson(decoded);
    if (session == null) {
      throw const SessionStorageException(SessionStorageErrorKind.corrupt);
    }
    return session;
  }

  /// Checks that the OS vault can be used, without creating a fake session.
  ///
  /// The probe only reads the configured [vaultKey]: it never writes, deletes
  /// or modifies any credential. Callers must keep synchronization disabled
  /// when this returns `false`.
  Future<bool> isAvailable() async {
    try {
      await _vault.read(vaultKey);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Creates or replaces the stored session idempotently.
  Future<void> save(SupabaseSession session) async {
    if (session.isEmpty) {
      // Message only: no session value is attached to the error.
      throw ArgumentError('accessToken must not be empty');
    }
    try {
      await _vault.write(vaultKey, jsonEncode(session.toJson()));
    } on SessionStorageException {
      rethrow;
    } catch (error) {
      throw SessionStorageException(SessionStorageErrorKind.write, error);
    }
  }

  /// Explicit update operation; same semantics as [save].
  Future<void> update(SupabaseSession session) => save(session);

  /// Removes the stored session. A missing entry is not an error.
  Future<void> clear() async {
    try {
      await _vault.delete(vaultKey);
    } on SessionStorageException {
      rethrow;
    } catch (error) {
      throw SessionStorageException(SessionStorageErrorKind.delete, error);
    }
  }

  /// Migrates a legacy plaintext access token into the secure vault.
  ///
  /// Safety rules:
  /// - The legacy row is deleted only after the secure copy is read back and
  ///   its access token matches the legacy value.
  /// - Any write/read/verification failure keeps the legacy row untouched.
  /// - If the deletion fails, the verified secure copy is kept and the result
  ///   asks the caller to retry later.
  /// - The operation is idempotent, so a later startup can retry safely.
  Future<LegacyMigrationResult> migrateLegacy({
    required String? Function() readLegacyAccessToken,
    required void Function() deleteLegacyAccessToken,
  }) async {
    final String? legacy;
    try {
      legacy = readLegacyAccessToken();
    } catch (error) {
      return LegacyMigrationResult(
        LegacyMigrationStatus.failed,
        error: SessionStorageException(SessionStorageErrorKind.read, error),
      );
    }
    if (legacy == null || legacy.trim().isEmpty) {
      return const LegacyMigrationResult(LegacyMigrationStatus.noLegacySession);
    }
    final legacySession = SupabaseSession(accessToken: legacy.trim());

    final SupabaseSession? current;
    try {
      current = await load();
    } on SessionStorageException catch (error) {
      return LegacyMigrationResult(LegacyMigrationStatus.failed, error: error);
    }

    if (current != null) {
      if (!_sameToken(current.accessToken, legacySession.accessToken)) {
        // A newer secure session exists. Keep both copies and let the caller
        // decide; never overwrite the secure copy with stale legacy data.
        return const LegacyMigrationResult(LegacyMigrationStatus.conflict);
      }
    } else {
      try {
        await save(legacySession);
      } on SessionStorageException catch (error) {
        return LegacyMigrationResult(LegacyMigrationStatus.failed, error: error);
      }

      final SupabaseSession? verified;
      try {
        verified = await load();
      } on SessionStorageException catch (error) {
        return LegacyMigrationResult(LegacyMigrationStatus.failed, error: error);
      }
      if (verified == null ||
          !_sameToken(verified.accessToken, legacySession.accessToken)) {
        return const LegacyMigrationResult(
          LegacyMigrationStatus.failed,
          error: SessionStorageException(SessionStorageErrorKind.corrupt),
        );
      }
    }

    try {
      deleteLegacyAccessToken();
    } catch (error) {
      return LegacyMigrationResult(
        LegacyMigrationStatus.retryPending,
        error: SessionStorageException(SessionStorageErrorKind.delete, error),
      );
    }
    return const LegacyMigrationResult(LegacyMigrationStatus.migrated);
  }

  /// Compares tokens ignoring peripheral whitespace only.
  ///
  /// The original legacy value in SQLite is never rewritten. Trimming here just
  /// avoids an artificial conflict when one copy was padded; a genuinely
  /// different token still yields [LegacyMigrationStatus.conflict].
  static bool _sameToken(String first, String second) =>
      first.trim() == second.trim();
}
