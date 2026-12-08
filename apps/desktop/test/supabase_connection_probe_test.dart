import 'dart:convert';

import 'package:amalfi_pos_desktop/services/supabase_connection_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('SupabaseConnectionProbe', () {
    test('reports missing configuration without making a request', () async {
      var requestSent = false;
      final probe = SupabaseConnectionProbe(
        projectUrl: 'https://project.supabase.co',
        publishableKey: '',
        clientFactory: () => MockClient((_) async {
          requestSent = true;
          return http.Response('{}', 200);
        }),
      );

      final result = await probe.check();

      expect(result.status, SupabaseConnectionStatus.notConfigured);
      expect(requestSent, isFalse);
    });

    test('checks the REST root with a public key using GET', () async {
      http.Request? sentRequest;
      final probe = SupabaseConnectionProbe(
        projectUrl: 'https://project.supabase.co/',
        publishableKey: 'sb_publishable_test',
        clientFactory: () => MockClient((request) async {
          sentRequest = request;
          return http.Response('{}', 200);
        }),
      );

      final result = await probe.check();

      expect(result.isConnected, isTrue);
      expect(sentRequest?.method, 'GET');
      expect(
        sentRequest?.url.toString(),
        'https://project.supabase.co/rest/v1/',
      );
      expect(sentRequest?.headers['apikey'], 'sb_publishable_test');
      expect(sentRequest?.headers['accept'], 'application/openapi+json');
    });

    test('rejects secret keys before making a request', () async {
      var requestSent = false;
      final probe = SupabaseConnectionProbe(
        projectUrl: 'https://project.supabase.co',
        publishableKey: 'sb_secret_do_not_use',
        clientFactory: () => MockClient((_) async {
          requestSent = true;
          return http.Response('{}', 200);
        }),
      );

      final result = await probe.check();

      expect(result.status, SupabaseConnectionStatus.invalidConfiguration);
      expect(requestSent, isFalse);
    });

    test('rejects legacy service-role JWTs', () async {
      final payload = base64Url
          .encode(utf8.encode(jsonEncode({'role': 'service_role'})))
          .replaceAll('=', '');
      var requestSent = false;
      final probe = SupabaseConnectionProbe(
        projectUrl: 'https://project.supabase.co',
        publishableKey: 'eyJ.$payload.signature',
        clientFactory: () => MockClient((_) async {
          requestSent = true;
          return http.Response('{}', 200);
        }),
      );

      final result = await probe.check();

      expect(result.status, SupabaseConnectionStatus.invalidConfiguration);
      expect(requestSent, isFalse);
    });

    test('reports rejected public API credentials', () async {
      final probe = SupabaseConnectionProbe(
        projectUrl: 'https://project.supabase.co',
        publishableKey: 'sb_publishable_test',
        clientFactory: () => MockClient((_) async => http.Response('{}', 401)),
      );

      final result = await probe.check();

      expect(result.status, SupabaseConnectionStatus.rejected);
      expect(result.httpStatusCode, 401);
    });

    test('does not send credentials to a non-HTTPS project URL', () async {
      var requestSent = false;
      final probe = SupabaseConnectionProbe(
        projectUrl: 'http://project.supabase.co',
        publishableKey: 'sb_publishable_test',
        clientFactory: () => MockClient((_) async {
          requestSent = true;
          return http.Response('{}', 200);
        }),
      );

      final result = await probe.check();

      expect(result.status, SupabaseConnectionStatus.invalidConfiguration);
      expect(requestSent, isFalse);
    });
  });
}
