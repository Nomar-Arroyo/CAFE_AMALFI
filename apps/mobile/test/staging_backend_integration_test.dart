import 'dart:io';

import 'package:amalfi_mobile/core/config/mobile_config.dart';
import 'package:amalfi_mobile/core/session/manager_backend.dart';
import 'package:amalfi_mobile/core/session/supabase_manager_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _stagingRef = 'qkvwvaykkblpgzabvtkx';
const _managerEmail = 'gerente.lectura@amalfi.demo';
const _restrictedEmail = 'restringido@amalfi.demo';

void main() {
  final environment = Platform.environment;
  final url = environment['STAGING_SUPABASE_URL'] ?? '';
  final publishableKey = environment['STAGING_SUPABASE_PUBLISHABLE_KEY'] ?? '';
  final password = environment['STAGING_USER_PASSWORD'] ?? '';
  final configured =
      url.isNotEmpty && publishableKey.isNotEmpty && password.isNotEmpty;
  SupabaseClient? client;
  SupabaseManagerBackend? backend;

  setUpAll(() {
    if (!configured) {
      return;
    }
    final uri = Uri.parse(url);
    if (uri.host != '$_stagingRef.supabase.co') {
      throw StateError('Staging tests only accept the approved staging URL.');
    }
    final config = MobileConfig(
      supabaseUrl: url,
      publishableKey: publishableKey,
    );
    if (!config.isValid) {
      throw StateError('Staging tests refuse privileged Supabase keys.');
    }
    client = SupabaseClient(url, publishableKey);
    backend = SupabaseManagerBackend(client!);
  });

  tearDownAll(() async {
    await client?.dispose();
  });

  test(
    'manager authenticates, reads profile and permissions, refreshes and logs out',
    () async {
      final service = backend!;
      await service.signInWithPassword(
        email: _managerEmail,
        password: password,
      );

      expect(service.currentUserId, isNotNull);
      final profile = await service.loadCurrentProfile();
      expect(profile.roleCodes, contains('gerente_lectura'));
      expect(
        profile.permissionCodes,
        containsAll({'org.read', 'settings.read'}),
      );
      expect(profile.branches, isNotEmpty);

      final refreshed = await client!.auth.refreshSession();
      expect(refreshed.session, isNotNull);

      await service.signOut();
      expect(service.currentUserId, isNull);
    },
    skip: configured
        ? false
        : 'Set STAGING_SUPABASE_URL, STAGING_SUPABASE_PUBLISHABLE_KEY and '
            'STAGING_USER_PASSWORD to run this test.',
  );

  test(
    'restricted user is denied the manager profile and permission view',
    () async {
      final service = backend!;
      await service.signInWithPassword(
        email: _restrictedEmail,
        password: password,
      );

      await expectLater(
        service.loadCurrentProfile(),
        throwsA(isA<ProfileAccessFailure>()),
      );
      await service.signOut();
      expect(service.currentUserId, isNull);
    },
    skip: configured
        ? false
        : 'Set STAGING_SUPABASE_URL, STAGING_SUPABASE_PUBLISHABLE_KEY and '
            'STAGING_USER_PASSWORD to run this test.',
  );
}
