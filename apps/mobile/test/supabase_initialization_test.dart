import 'package:amalfi_mobile/core/config/mobile_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Supabase initializes with empty persisted auth storage', () async {
    SharedPreferences.setMockInitialValues({});
    const config = MobileConfig.fromEnvironment;

    await Supabase.initialize(
      url: config.isValid ? config.supabaseUrl : 'https://unit-test.supabase.co',
      publishableKey: config.isValid
          ? config.publishableKey
          : 'sb_publishable_unit_test',
      debug: false,
    );

    expect(Supabase.instance.isInitialized, isTrue);
    expect(Supabase.instance.client.auth.currentSession, isNull);
  });
}
