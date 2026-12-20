import 'dart:convert';

import 'package:amalfi_pos_desktop/services/supabase_config.dart';
import 'package:flutter_test/flutter_test.dart';

const _stagingHost = 'qkvwvaykkblpgzabvtkx.supabase.co';
const _productionHost = 'sqgjtcfjkoolpcoyyqph.supabase.co';

void main() {
  group('SupabaseConfig HTTPS and host validation', () {
    test('accepts the staging host and normalises the origin', () {
      final config = SupabaseConfig(
        url: 'https://$_stagingHost:443/',
        anonKey: 'sb_publishable_synthetic',
        environment: SupabaseEnvironment.staging,
      );

      expect(config.baseUrl.toString(), 'https://$_stagingHost');
      expect(config.environment, SupabaseEnvironment.staging);
    });

    test('accepts uppercase hosts and normalises them', () {
      final config = SupabaseConfig(
        url: 'https://QKVWVAYKKBLPGZABVTKX.SUPABASE.CO',
        anonKey: 'sb_publishable_synthetic',
        environment: SupabaseEnvironment.staging,
      );

      expect(config.baseUrl.host, _stagingHost);
    });

    test('rejects plain HTTP', () {
      expect(
        () => SupabaseConfig(
          url: 'http://$_stagingHost',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
    });

    test('rejects unknown hosts', () {
      expect(
        () => SupabaseConfig(
          url: 'https://example.supabase.co',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
    });

    test('rejects non-standard ports', () {
      for (final port in [80, 5432, 8443]) {
        expect(
          () => SupabaseConfig(
            url: 'https://$_stagingHost:$port',
            anonKey: 'sb_publishable_synthetic',
            environment: SupabaseEnvironment.staging,
          ),
          throwsArgumentError,
          reason: 'port $port must be rejected',
        );
      }
    });

    test('rejects malformed URLs', () {
      for (final url in [
        '',
        '   ',
        _stagingHost,
        'https://',
        'ftp://$_stagingHost',
        '//$_stagingHost',
        'https://$_stagingHost:',
      ]) {
        expect(
          () => SupabaseConfig(
            url: url,
            anonKey: 'sb_publishable_synthetic',
            environment: SupabaseEnvironment.staging,
          ),
          throwsArgumentError,
          reason: 'URL "$url" must be rejected',
        );
      }
    });

    test('rejects embedded credentials', () {
      expect(
        () => SupabaseConfig(
          url: 'https://user:password@$_stagingHost',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
    });

    test('rejects paths, queries and fragments', () {
      for (final suffix in ['/rest/v1/', '?apikey=1', '#fragment']) {
        expect(
          () => SupabaseConfig(
            url: 'https://$_stagingHost$suffix',
            anonKey: 'sb_publishable_synthetic',
            environment: SupabaseEnvironment.staging,
          ),
          throwsArgumentError,
          reason: 'suffix "$suffix" must be rejected',
        );
      }
    });

    test('rejects whitespace in the URL or key', () {
      expect(
        () => SupabaseConfig(
          url: ' https://$_stagingHost',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
      expect(
        () => SupabaseConfig(
          url: 'https://$_stagingHost ',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
      expect(
        () => SupabaseConfig(
          url: 'https://$_stagingHost',
          anonKey: ' public-anon-key ',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
    });

    test('keeps staging and production isolated', () {
      expect(
        () => SupabaseConfig(
          url: 'https://$_productionHost',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        ),
        throwsArgumentError,
      );
      expect(
        () => SupabaseConfig(
          url: 'https://$_stagingHost',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.production,
        ),
        throwsArgumentError,
      );
      final production = SupabaseConfig(
        url: 'https://$_productionHost',
        anonKey: 'sb_publishable_synthetic',
        environment: SupabaseEnvironment.production,
      );
      expect(production.baseUrl.host, _productionHost);
    });

    test('no production default is configured at compile time', () {
      expect(SupabaseConfig.fromEnvironment(), isNull);
    });
  });

  group('Public key validation', () {
    String jwt(String role, {String ref = 'qkvwvaykkblpgzabvtkx'}) {
      String part(Object value) =>
          base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
      return '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
          '${part({'role': role, 'ref': ref})}.'
          '${base64Url.encode(List<int>.filled(32, 0)).replaceAll('=', '')}';
    }

    test('accepts structurally valid legacy anon JWT', () {
      expect(
        SupabaseConfig(
          url: 'https://$_stagingHost',
          anonKey: jwt('anon'),
          environment: SupabaseEnvironment.staging,
        ).anonKey,
        jwt('anon'),
      );
    });

    test('rejects privileged, unknown, malformed and wrong-project keys', () {
      for (final key in [
        'sb_secret_synthetic',
        'sb_publishable_',
        'unknown-key',
        'sb_publishable_synthetic\n',
        jwt('service_role'),
        jwt('authenticated'),
        jwt('anon', ref: 'sqgjtcfjkoolpcoyyqph'),
        '${jwt('anon')}.extra',
      ]) {
        expect(
          () => SupabaseConfig(
            url: 'https://$_stagingHost',
            anonKey: key,
            environment: SupabaseEnvironment.staging,
          ),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.invalidValue,
              'invalidValue',
              isNull,
            ),
          ),
        );
      }
    });
  });

  group('Configuration error hygiene', () {
    test('never retains a URL with embedded credentials', () {
      const sensitiveUrl = 'https://user:password@$_stagingHost';
      try {
        SupabaseConfig(
          url: sensitiveUrl,
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        );
        fail('expected an ArgumentError');
      } on ArgumentError catch (error) {
        expect(error.invalidValue, isNull);
        expect(error.toString(), isNot(contains('password')));
        expect(error.toString(), isNot(contains('user:')));
        expect(error.toString(), isNot(contains(_stagingHost)));
      }
    });

    test('never retains an unknown host in invalidValue', () {
      try {
        SupabaseConfig(
          url: 'https://evil.example',
          anonKey: 'sb_publishable_synthetic',
          environment: SupabaseEnvironment.staging,
        );
        fail('expected an ArgumentError');
      } on ArgumentError catch (error) {
        expect(error.invalidValue, isNull);
        expect(error.toString(), isNot(contains('evil.example')));
        expect(error.message, contains('host is not allowed'));
      }
    });

    test('never retains the rejected key value', () {
      try {
        SupabaseConfig(
          url: 'https://$_stagingHost',
          anonKey: ' ',
          environment: SupabaseEnvironment.staging,
        );
        fail('expected an ArgumentError');
      } on ArgumentError catch (error) {
        expect(error.invalidValue, isNull);
        expect(error.message, contains('anonKey'));
      }
    });
  });
}
