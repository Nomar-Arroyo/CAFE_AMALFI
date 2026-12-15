import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show Platform;

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'session_store.dart';

/// Maximum size, in bytes, of a credential blob accepted by Windows.
///
/// Windows documents `CRED_MAX_CREDENTIAL_BLOB_SIZE` as `5 * 512`, but
/// `win32` 6.4.0 does not expose the constant, so it is declared explicitly.
const int windowsCredentialBlobLimitBytes = 2560;

/// Validates the encoded blob size without touching Win32.
///
/// Credential Manager limits the *bytes* of the blob, not the number of
/// characters, so the value is measured after UTF-8 encoding. Oversized values
/// are rejected with [SessionStorageErrorKind.tooLarge]; they are never
/// truncated, compressed or split, and no value content reaches the error.
void validateCredentialBlobSize(String value) {
  final size = utf8.encode(value).length;
  if (size > windowsCredentialBlobLimitBytes) {
    throw const SessionStorageException(SessionStorageErrorKind.tooLarge);
  }
}

/// [SessionVault] backed by Windows Credential Manager.
///
/// Values are stored as generic credentials under
/// `<targetPrefix>.<key>`. Credential Manager protects the blob with the
/// logged-in Windows account, so a token never touches the SQLite database.
///
/// The binding is intentionally thin: [SecureSessionStore] owns the migration
/// and error semantics, and tests inject a fake vault instead of calling Win32.
class WindowsCredentialVault implements SessionVault {
  WindowsCredentialVault({this.targetPrefix = 'CafeAmalfi.POS'})
      : assert(targetPrefix != '');

  final String targetPrefix;

  String _targetName(String key) => '$targetPrefix.$key';

  void _requireWindows() {
    if (!Platform.isWindows) {
      throw const SessionStorageException(SessionStorageErrorKind.unavailable);
    }
  }

  @override
  Future<void> write(String key, String value) async {
    _requireWindows();
    try {
      _writeCredential(_targetName(key), value);
    } on SessionStorageException {
      rethrow;
    } catch (error) {
      throw SessionStorageException(SessionStorageErrorKind.write, error);
    }
  }

  @override
  Future<String?> read(String key) async {
    _requireWindows();
    try {
      return _readCredential(_targetName(key));
    } on SessionStorageException {
      rethrow;
    } catch (error) {
      throw SessionStorageException(SessionStorageErrorKind.read, error);
    }
  }

  @override
  Future<void> delete(String key) async {
    _requireWindows();
    try {
      _deleteCredential(_targetName(key));
    } on SessionStorageException {
      rethrow;
    } catch (error) {
      throw SessionStorageException(SessionStorageErrorKind.delete, error);
    }
  }

  void _writeCredential(String targetName, String value) {
    // Reject an oversized blob before any Win32 call. The caller (SecureSessionStore
    // migration) keeps the legacy row when this throws, so nothing is lost.
    validateCredentialBlobSize(value);
    using((arena) {
      final target = arena.pwstr(targetName);
      final userName = arena.pwstr('CafeAmalfi POS');
      final bytes = utf8.encode(value);
      final blob = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
      if (bytes.isNotEmpty) {
        blob.asTypedList(bytes.length).setAll(0, bytes);
      }
      final credential = arena<CREDENTIAL>();
      credential.ref
        ..Type = CRED_TYPE_GENERIC
        ..TargetName = target
        ..Persist = CRED_PERSIST_LOCAL_MACHINE
        ..UserName = userName
        ..CredentialBlob = blob
        ..CredentialBlobSize = bytes.length;
      final result = CredWrite(credential, 0);
      if (!result.value) {
        throw SessionStorageException(SessionStorageErrorKind.write, result.error);
      }
    });
  }

  String? _readCredential(String targetName) {
    return using((arena) {
      final target = arena.pcwstr(targetName);
      final pointer = arena<Pointer<CREDENTIAL>>();
      final result = CredRead(target, CRED_TYPE_GENERIC, pointer);
      if (!result.value) {
        if (result.error == ERROR_NOT_FOUND) return null;
        throw SessionStorageException(SessionStorageErrorKind.read, result.error);
      }
      try {
        final credential = pointer.value.ref;
        final size = credential.CredentialBlobSize;
        if (size <= 0) return '';
        final blob = credential.CredentialBlob.asTypedList(size);
        return utf8.decode(blob);
      } finally {
        if (!pointer.value.isNull) CredFree(pointer.value);
      }
    });
  }

  void _deleteCredential(String targetName) {
    using((arena) {
      final target = arena.pcwstr(targetName);
      final result = CredDelete(target, CRED_TYPE_GENERIC);
      if (!result.value && result.error != ERROR_NOT_FOUND) {
        throw SessionStorageException(SessionStorageErrorKind.delete, result.error);
      }
    });
  }
}
