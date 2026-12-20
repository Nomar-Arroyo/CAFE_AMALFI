import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'secure_session_storage.dart';

class FlutterSecureStore implements SecureStore {
  FlutterSecureStore({this.storage = const FlutterSecureStorage()});

  final FlutterSecureStorage storage;

  @override
  Future<void> initialize() async {
    if (kIsWeb) {
      throw StateError(
        'La persistencia segura del piloto requiere una app nativa.',
      );
    }
    // Use the SDK's legacy preference backend; discard, never migrate sessions.
    final preferences = await SharedPreferences.getInstance();
    for (final ref in ['qkvwvaykkblpgzabvtkx', 'sqgjtcfjkoolpcoyyqph']) {
      if (!await preferences.remove('sb-$ref-auth-token')) {
        throw StateError('No se pudo eliminar la sesión antigua.');
      }
    }
  }

  @override
  Future<String?> read(String key) => storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => storage.delete(key: key);
}
