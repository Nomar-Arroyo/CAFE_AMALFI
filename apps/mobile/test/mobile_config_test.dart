import 'dart:convert';

import 'package:amalfi_mobile/core/config/mobile_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts an HTTPS Supabase URL and a publishable key', () {
    const config = MobileConfig(
      supabaseUrl: 'https://staging.supabase.co',
      publishableKey: 'sb_publishable_test',
    );

    expect(config.isValid, isTrue);
  });

  test('rejects a service role JWT before client initialization', () {
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({'role': 'service_role'})))
        .replaceAll('=', '');
    final config = MobileConfig(
      supabaseUrl: 'https://staging.supabase.co',
      publishableKey: 'header.$payload.signature',
    );

    expect(config.isValid, isFalse);
    expect(config.configurationError, contains('publishable'));
  });

  test('rejects non-HTTPS Supabase URLs', () {
    const config = MobileConfig(
      supabaseUrl: 'http://staging.supabase.co',
      publishableKey: 'sb_publishable_test',
    );

    expect(config.isValid, isFalse);
  });
}
