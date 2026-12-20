import 'dart:convert';

class MobileConfig {
  const MobileConfig({
    required this.environment,
    required this.supabaseUrl,
    required this.publishableKey,
  });

  static const fromEnvironment = MobileConfig(
    environment: String.fromEnvironment('SUPABASE_ENVIRONMENT'),
    supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
    publishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
  );

  static const _hosts = {
    'staging': 'qkvwvaykkblpgzabvtkx.supabase.co',
    'production': 'sqgjtcfjkoolpcoyyqph.supabase.co',
  };

  final String environment;
  final String supabaseUrl;
  final String publishableKey;

  bool get isValid => configurationError == null;

  String? get configurationError {
    if (environment == 'development') {
      return 'Development no tiene un endpoint autorizado. '
          'La conexión permanece deshabilitada.';
    }
    final allowedHost = _hosts[environment];
    if (allowedHost == null) {
      return 'Selecciona SUPABASE_ENVIRONMENT explícitamente: '
          'development, staging o production.';
    }

    final uri = Uri.tryParse(supabaseUrl);
    if (uri == null ||
        !RegExp(r'^https://[a-zA-Z0-9.-]+(?::443)?/?$').hasMatch(supabaseUrl) ||
        RegExp(r'\s').hasMatch(supabaseUrl) ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      return 'Configura solo el origen HTTPS de Supabase, sin credenciales, '
          'ruta, parámetros ni puertos distintos de 443.';
    }
    if (uri.host != allowedHost) {
      return 'La URL de Supabase no corresponde al entorno seleccionado.';
    }

    if (!_isPublicKey(publishableKey, allowedHost.split('.').first)) {
      return 'La app solo admite una clave publishable pública o un JWT anon '
          'válido; no uses claves secretas ni privilegiadas.';
    }
    return null;
  }

  static bool _isPublicKey(String key, String projectRef) {
    if (RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key) &&
        !RegExp(r'\s').hasMatch(key)) {
      return true;
    }

    final parts = key.split('.');
    if (parts.length != 3 ||
        parts.any((part) => !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(part))) {
      return false;
    }
    try {
      final decoded = parts.map((part) {
        final bytes = base64Url.decode(base64Url.normalize(part));
        if (base64Url.encode(bytes).replaceAll('=', '') != part) {
          throw const FormatException('JWT no canónico.');
        }
        return bytes;
      }).toList();
      final header = jsonDecode(utf8.decode(decoded[0]));
      final payload = jsonDecode(utf8.decode(decoded[1]));
      return header is Map &&
          header['alg'] == 'HS256' &&
          header['typ'] == 'JWT' &&
          decoded[2].length == 32 &&
          payload is Map &&
          payload['role'] == 'anon' &&
          (!payload.containsKey('ref') || payload['ref'] == projectRef);
    } on FormatException {
      return false;
    }
  }
}
