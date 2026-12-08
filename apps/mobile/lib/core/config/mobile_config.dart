import 'dart:convert';

class MobileConfig {
  const MobileConfig({required this.supabaseUrl, required this.publishableKey});

  static const fromEnvironment = MobileConfig(
    supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
    publishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
  );

  final String supabaseUrl;
  final String publishableKey;

  bool get isValid => configurationError == null;

  String? get configurationError {
    final uri = Uri.tryParse(supabaseUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        supabaseUrl.trim() != supabaseUrl) {
      return 'Configura una URL HTTPS válida de Supabase.';
    }

    if (publishableKey.isEmpty || publishableKey.trim() != publishableKey) {
      return 'Configura la publishable key de Supabase.';
    }

    if (_isPrivilegedKey(publishableKey)) {
      return 'La app solo admite una clave publishable; no uses claves secretas.';
    }

    return null;
  }

  static bool _isPrivilegedKey(String key) {
    if (key.startsWith('sb_secret_')) {
      return true;
    }

    final parts = key.split('.');
    if (parts.length != 3) {
      return false;
    }

    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      return payload is Map && payload['role'] == 'service_role';
    } on FormatException {
      return false;
    }
  }
}
