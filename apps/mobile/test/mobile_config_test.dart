import 'dart:convert';

import 'package:amalfi_mobile/core/config/mobile_config.dart';
import 'package:flutter_test/flutter_test.dart';

const _stagingHost = 'qkvwvaykkblpgzabvtkx.supabase.co';
const _productionHost = 'sqgjtcfjkoolpcoyyqph.supabase.co';

MobileConfig _config({
  String environment = 'staging',
  String url = 'https://$_stagingHost',
  String key = 'sb_publishable_unit_test',
}) => MobileConfig(
  environment: environment,
  supabaseUrl: url,
  publishableKey: key,
);

String _segment(Object value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

String _jwt({
  Object? payload = const {'role': 'anon', 'ref': 'qkvwvaykkblpgzabvtkx'},
  Object? header = const {'alg': 'HS256', 'typ': 'JWT'},
}) =>
    '${_segment(header!)}.${_segment(payload!)}.'
    '${base64Url.encode(List<int>.filled(32, 0)).replaceAll('=', '')}';

void main() {
  test('compiled configuration has no implicit environment default', () {
    expect(
      MobileConfig.fromEnvironment.environment,
      const String.fromEnvironment('SUPABASE_ENVIRONMENT'),
    );
  });

  for (final environment in [
    '',
    'unknown',
    'Staging',
    ' staging',
    'staging ',
  ]) {
    test('rejects missing or unknown environment [$environment]', () {
      expect(_config(environment: environment).isValid, isFalse);
    });
  }

  test('empty configuration is invalid', () {
    expect(_config(environment: '', url: '', key: '').isValid, isFalse);
  });

  for (final host in [_stagingHost, _productionHost, 'localhost']) {
    test('development remains unconfigured for $host', () {
      final config = _config(environment: 'development', url: 'https://$host');
      expect(config.isValid, isFalse);
      expect(config.configurationError, contains('no tiene un endpoint'));
    });
  }

  test('accepts only the selected approved project', () {
    expect(_config().isValid, isTrue);
    expect(
      _config(
        environment: 'production',
        url: 'https://$_productionHost',
      ).isValid,
      isTrue,
    );
    expect(_config(url: 'https://$_productionHost').isValid, isFalse);
    expect(_config(environment: 'production').isValid, isFalse);
  });

  for (final host in [
    'unknown.supabase.co',
    '$_stagingHost.evil.example',
    'evil.$_stagingHost',
    '$_stagingHost.',
    'localhost',
    '127.0.0.1',
    'staging.supabase.co',
  ]) {
    test('rejects host outside allowlist: $host', () {
      expect(_config(url: 'https://$host').isValid, isFalse);
    });
  }

  for (final suffix in ['', '/', ':443', ':443/']) {
    test('accepts origin-only HTTPS form [$suffix]', () {
      expect(_config(url: 'https://$_stagingHost$suffix').isValid, isTrue);
    });
  }

  for (final url in [
    '',
    'http://$_stagingHost',
    'https://$_stagingHost:80',
    'https://$_stagingHost:444',
    'https://$_stagingHost:',
    'https://$_stagingHost:/',
    'https://user:password@$_stagingHost',
    'https://@$_stagingHost',
    'https://$_stagingHost/auth/v1',
    'https://$_stagingHost//',
    'https://$_stagingHost/../',
    'https://$_stagingHost/%2e',
    'https://$_stagingHost?',
    'https://$_stagingHost?key=value',
    'https://$_stagingHost#',
    'https://$_stagingHost#fragment',
    ' https://$_stagingHost',
    'https://$_stagingHost ',
    'https://$_stagingHost\n',
    'https://qkvwvaykkblpgzabvtkx.\tsupabase.co',
    'https://%71kvwvaykkblpgzabvtkx.supabase.co',
    'https://$_stagingHost\\',
  ]) {
    test('rejects non-origin or malformed URL ${jsonEncode(url)}', () {
      expect(_config(url: url).isValid, isFalse);
    });
  }

  test('accepts structurally valid legacy anon JWT', () {
    expect(_config(key: _jwt()).isValid, isTrue);
    expect(_config(key: _jwt(payload: {'role': 'anon'})).isValid, isTrue);
  });

  for (final role in ['service_role', 'authenticated', 'admin', '', null]) {
    test('rejects privileged, unknown and missing JWT role [$role]', () {
      final config = _config(key: _jwt(payload: {'role': role}));
      expect(config.isValid, isFalse);
      expect(config.configurationError, contains('publishable'));
    });
  }

  test('rejects legacy anon JWT for a different project', () {
    expect(
      _config(
        key: _jwt(payload: {'role': 'anon', 'ref': 'sqgjtcfjkoolpcoyyqph'}),
      ).isValid,
      isFalse,
    );
  });

  for (final key in [
    '',
    'arbitrary-key',
    'sb_secret_unit_test',
    'sb_publishable_',
    'sb_publishable_test.secret',
    ' sb_publishable_test',
    'sb_publishable_test ',
    'sb_publishable_test\n',
    'sb_publishable_te st',
    'header.payload.signature',
    'eyJhbGciOiJIUzI1NiJ9.%%%._signature',
    '${_jwt()}.extra',
    '${_segment({'alg': 'HS256', 'typ': 'JWT'})}.${_segment({'role': 'anon'})}.AA',
    _jwt(header: {'alg': 'none', 'typ': 'JWT'}),
    _jwt(header: ['not-a-header']),
    _jwt(payload: ['not-a-payload']),
    _jwt(payload: {'ref': 'qkvwvaykkblpgzabvtkx'}),
  ]) {
    test('rejects malformed or non-public key case ${key.hashCode}', () {
      final config = _config(key: key);
      expect(config.isValid, isFalse);
      expect(
        config.configurationError,
        isNot(contains(key.isEmpty ? 'SECRET' : key)),
      );
    });
  }
}
