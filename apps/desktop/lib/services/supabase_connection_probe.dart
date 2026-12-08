import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

enum SupabaseConnectionStatus {
  connected,
  notConfigured,
  invalidConfiguration,
  rejected,
  unavailable,
  apiError,
}

class SupabaseConnectionCheck {
  const SupabaseConnectionCheck({
    required this.status,
    required this.message,
    this.httpStatusCode,
  });

  final SupabaseConnectionStatus status;
  final String message;
  final int? httpStatusCode;

  bool get isConnected => status == SupabaseConnectionStatus.connected;
}

class SupabaseConnectionProbe {
  SupabaseConnectionProbe({
    required this.projectUrl,
    required this.publishableKey,
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  factory SupabaseConnectionProbe.fromEnvironment() => SupabaseConnectionProbe(
    projectUrl: const String.fromEnvironment('SUPABASE_URL'),
    publishableKey: const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
  );

  final String projectUrl;
  final String publishableKey;
  final http.Client Function() _clientFactory;

  Future<SupabaseConnectionCheck> check() async {
    final url = Uri.tryParse(projectUrl.trim());
    final key = publishableKey.trim();

    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        (url.hasPort && url.port != 443) ||
        url.userInfo.isNotEmpty ||
        (url.path.isNotEmpty && url.path != '/') ||
        url.hasQuery ||
        url.hasFragment) {
      return const SupabaseConnectionCheck(
        status: SupabaseConnectionStatus.invalidConfiguration,
        message: 'La URL del proyecto Supabase no es válida.',
      );
    }

    if (key.isEmpty) {
      return const SupabaseConnectionCheck(
        status: SupabaseConnectionStatus.notConfigured,
        message:
            'Configura SUPABASE_URL y SUPABASE_PUBLISHABLE_KEY para probar.',
      );
    }

    if (!_isPublicApiKey(key)) {
      return const SupabaseConnectionCheck(
        status: SupabaseConnectionStatus.invalidConfiguration,
        message: 'Usa una clave publishable o anon. Las claves secret/service_role no se permiten.',
      );
    }

    final client = _clientFactory();
    try {
      final response = await client
          .get(
            url.replace(path: '/rest/v1/'),
            headers: {'apikey': key, 'accept': 'application/openapi+json'},
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return SupabaseConnectionCheck(
          status: SupabaseConnectionStatus.connected,
          message: 'La API REST de Supabase responde correctamente.',
          httpStatusCode: response.statusCode,
        );
      }

      if (response.statusCode == 401) {
        return SupabaseConnectionCheck(
          status: SupabaseConnectionStatus.rejected,
          message: 'Supabase rechazó la clave pública configurada.',
          httpStatusCode: response.statusCode,
        );
      }

      if (response.statusCode == 403) {
        return SupabaseConnectionCheck(
          status: SupabaseConnectionStatus.rejected,
          message: 'La API respondió, pero no permite este acceso.',
          httpStatusCode: response.statusCode,
        );
      }

      return SupabaseConnectionCheck(
        status: response.statusCode >= 500
            ? SupabaseConnectionStatus.unavailable
            : SupabaseConnectionStatus.apiError,
        message: 'La API de Supabase respondió con un error.',
        httpStatusCode: response.statusCode,
      );
    } on TimeoutException {
      return const SupabaseConnectionCheck(
        status: SupabaseConnectionStatus.unavailable,
        message: 'La solicitud a Supabase agotó el tiempo de espera.',
      );
    } on SocketException {
      return const SupabaseConnectionCheck(
        status: SupabaseConnectionStatus.unavailable,
        message: 'No se pudo alcanzar la API de Supabase.',
      );
    } on HandshakeException {
      return const SupabaseConnectionCheck(
        status: SupabaseConnectionStatus.unavailable,
        message: 'No se pudo validar la conexión TLS con Supabase.',
      );
    } on http.ClientException {
      return const SupabaseConnectionCheck(
        status: SupabaseConnectionStatus.unavailable,
        message: 'No se pudo completar la solicitud a Supabase.',
      );
    } finally {
      client.close();
    }
  }

  bool _isPublicApiKey(String key) {
    if (key.startsWith('sb_publishable_')) return true;
    if (!key.startsWith('eyJ')) return false;

    final parts = key.split('.');
    if (parts.length != 3) return false;

    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      return payload is Map && payload['role'] == 'anon';
    } on FormatException {
      return false;
    }
  }
}
