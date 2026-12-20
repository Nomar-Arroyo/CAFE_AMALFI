import 'package:amalfi_mobile/core/session/secure_supabase_auth_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MemorySecureKeyValueStore implements SecureKeyValueStore {
  final Map<String, String> values = {};
  Object? readError;
  Object? writeError;
  Object? deleteError;
  bool corruptNextReadAfterWrite = false;

  @override
  Future<String?> read(String key) async {
    if (readError != null) {
      throw readError!;
    }
    final value = values[key];
    if (corruptNextReadAfterWrite && value != null) {
      corruptNextReadAfterWrite = false;
      return '$value-corrupted';
    }
    return value;
  }

  @override
  Future<void> write(String key, String value) async {
    if (writeError != null) {
      throw writeError!;
    }
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (deleteError != null) {
      throw deleteError!;
    }
    values.remove(key);
  }
}

class MemoryLegacySessionStorage implements LocalStorage {
  MemoryLegacySessionStorage({this.session});

  String? session;
  bool initialized = false;
  bool failNextRemoval = false;

  @override
  Future<void> initialize() async {
    initialized = true;
  }

  @override
  Future<bool> hasAccessToken() async => session != null;

  @override
  Future<String?> accessToken() async => session;

  @override
  Future<void> persistSession(String persistSessionString) async {
    session = persistSessionString;
  }

  @override
  Future<void> removePersistedSession() async {
    if (failNextRemoval) {
      failNextRemoval = false;
      throw StateError('legacy removal failure');
    }
    session = null;
  }
}

class MemoryLegacyPkceStorage implements GotrueAsyncStorage {
  final Map<String, String> values = {};
  bool failNextRemoval = false;

  @override
  Future<String?> getItem({required String key}) async => values[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    if (failNextRemoval) {
      failNextRemoval = false;
      throw StateError('legacy removal failure');
    }
    values.remove(key);
  }
}
