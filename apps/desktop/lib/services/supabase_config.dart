import 'dart:convert';

/// Compile-time Supabase connection settings.
///
/// Only the public project URL and the public publishable/anon key are
/// supported here. Service-role keys, JWT secrets and database passwords must
/// never be compiled into the desktop app.
///
/// The URL is parsed as a URI and validated against an explicit per-environment
/// host allowlist. HTTP, unknown hosts, embedded credentials, non-standard
/// ports, paths, queries and fragments are rejected.
enum SupabaseEnvironment {
  staging(label: 'staging', allowedHosts: {'qkvwvaykkblpgzabvtkx.supabase.co'}),
  production(
    label: 'production',
    allowedHosts: {'sqgjtcfjkoolpcoyyqph.supabase.co'},
  );

  const SupabaseEnvironment({required this.label, required this.allowedHosts});

  final String label;
  final Set<String> allowedHosts;

  static SupabaseEnvironment? fromName(String value) {
    final normalized = value.trim().toLowerCase();
    for (final environment in values) {
      if (environment.label == normalized) return environment;
    }
    return null;
  }
}

class SupabaseConfig {
  SupabaseConfig({
    required String url,
    required this.anonKey,
    required this.environment,
    this.timeout = const Duration(seconds: 20),
  }) : baseUrl = _validate(url, environment) {
    // Messages never carry the value: a rejected URL or key must not be
    // retained in `ArgumentError.invalidValue`.
    if (!_isPublicKey(anonKey, baseUrl.host.split('.').first)) {
      throw ArgumentError(
        'anonKey must be a public publishable key or anon JWT',
      );
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError('timeout must be positive');
    }
  }

  final Uri baseUrl;
  final String anonKey;
  final SupabaseEnvironment environment;
  final Duration timeout;

  /// Reads compile-time defines.
  ///
  /// Returns `null` when the project is not configured, so the desktop app can
  /// keep working fully offline. `SUPABASE_ENVIRONMENT` is required whenever a
  /// URL and key are present; there is deliberately no production default.
  static SupabaseConfig? fromEnvironment() {
    const url = String.fromEnvironment('SUPABASE_URL');
    const anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
    const environmentName = String.fromEnvironment('SUPABASE_ENVIRONMENT');

    if (url.trim().isEmpty || anonKey.trim().isEmpty) return null;
    if (environmentName.trim().isEmpty) {
      throw ArgumentError('SUPABASE_ENVIRONMENT must be staging or production');
    }
    final environment = SupabaseEnvironment.fromName(environmentName);
    if (environment == null) {
      throw ArgumentError('SUPABASE_ENVIRONMENT must be staging or production');
    }
    return SupabaseConfig(url: url, anonKey: anonKey, environment: environment);
  }

  /// Validates [value] and returns the normalized origin.
  ///
  /// Every rejection uses a message-only [ArgumentError]: the raw URL never
  /// becomes `ArgumentError.invalidValue`, so a URL with embedded credentials
  /// cannot survive inside the exception for a later log to print.
  static Uri _validate(String value, SupabaseEnvironment environment) {
    if (value.isEmpty || value.trim() != value) {
      throw ArgumentError('url must not be empty or padded');
    }
    if (RegExp(r'\s').hasMatch(value)) {
      throw ArgumentError('url must not contain whitespace');
    }

    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        uri.scheme != 'https' ||
        uri.host.isEmpty) {
      throw ArgumentError('url must be an absolute https URL');
    }
    if (uri.userInfo.isNotEmpty) {
      throw ArgumentError('url must not embed credentials');
    }
    // `Uri` silently drops an empty port (`https://host:` parses like
    // `https://host`), so inspect the raw authority to reject that malformed
    // form. User info is already rejected above, so a trailing colon can only
    // be an empty port separator.
    final authorityStart = value.indexOf('://') + 3;
    final rest = value.substring(authorityStart);
    final authorityEnd = rest.indexOf(RegExp(r'[/?#]'));
    final rawAuthority = authorityEnd == -1
        ? rest
        : rest.substring(0, authorityEnd);
    if (rawAuthority.endsWith(':')) {
      throw ArgumentError('url must not declare an empty port');
    }
    if (uri.hasQuery || uri.hasFragment) {
      throw ArgumentError('url must not include query or fragment');
    }
    if (uri.path.isNotEmpty && uri.path != '/') {
      throw ArgumentError('url must not include a path');
    }
    // HTTPS default port is accepted and normalised. Any other port is
    // rejected, including the common typos 80, 5432 and 8443.
    if (uri.hasPort && uri.port != 443) {
      throw ArgumentError('url must use port 443');
    }

    final host = uri.host.toLowerCase();
    if (!environment.allowedHosts.contains(host)) {
      throw ArgumentError('host is not allowed for ${environment.label}');
    }

    // Normalised origin: always https, lowercase host, no default port, no
    // trailing slash, path, query or fragment.
    return Uri(scheme: 'https', host: host);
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
          throw const FormatException('Noncanonical JWT');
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

  @override
  String toString() =>
      'SupabaseConfig(${baseUrl.toString()}, ${environment.label})';
}
