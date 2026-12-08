import 'dart:async';

import 'package:amalfi_mobile/core/session/manager_backend.dart';
import 'package:amalfi_mobile/features/manager/profile/manager_profile.dart';
import 'package:amalfi_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('manager can log in, see their profile and sign out', (
    tester,
  ) async {
    final backend = _FakeManagerBackend();
    await tester.pumpWidget(AmalfiMobileApp(backend: backend));

    expect(find.text('Iniciar sesión'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('login-email')),
      'manager@test',
    );
    await tester.enterText(find.byKey(const Key('login-password')), 'password');
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    expect(find.text('María Gerente'), findsOneWidget);
    expect(find.text('Café Amalfi Staging'), findsOneWidget);
    expect(find.text('Sucursal Centro'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sign-out')));
    await tester.pumpAndSettle();

    expect(find.text('Iniciar sesión'), findsOneWidget);
  });

  testWidgets('user without the manager permission is denied', (tester) async {
    final backend = _FakeManagerBackend(restricted: true);
    await tester.pumpWidget(AmalfiMobileApp(backend: backend));

    await tester.enterText(
      find.byKey(const Key('login-email')),
      'limited@test',
    );
    await tester.enterText(find.byKey(const Key('login-password')), 'password');
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    expect(find.text('Acceso no disponible'), findsOneWidget);
    expect(find.text('María Gerente'), findsNothing);
    expect(
      find.text('No se pudieron verificar los permisos de esta cuenta.'),
      findsOneWidget,
    );
  });

  testWidgets('restores an existing authenticated session on startup', (
    tester,
  ) async {
    final backend = _FakeManagerBackend(startAuthenticated: true);
    await tester.pumpWidget(AmalfiMobileApp(backend: backend));
    await tester.pumpAndSettle();

    expect(find.text('María Gerente'), findsOneWidget);
    expect(find.text('Iniciar sesión'), findsNothing);
  });
}

class _FakeManagerBackend implements ManagerBackend {
  _FakeManagerBackend({
    this.restricted = false,
    bool startAuthenticated = false,
  }) : _userId = startAuthenticated ? 'manager-id' : null;

  final bool restricted;
  final StreamController<String?> _changes =
      StreamController<String?>.broadcast();
  String? _userId;

  static const _managerProfile = ManagerProfile(
    displayName: 'María Gerente',
    organizationName: 'Café Amalfi Staging',
    roleCodes: {'gerente_lectura'},
    roleNames: {'Gerente de lectura'},
    permissionCodes: {'org.read', 'settings.read'},
    branches: [
      BranchAccess(name: 'Sucursal Centro', code: 'A1', status: 'active'),
    ],
  );

  @override
  String? get currentUserId => _userId;

  @override
  Stream<String?> get userIdChanges => _changes.stream;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    _userId = restricted ? 'restricted-id' : 'manager-id';
    _changes.add(_userId);
  }

  @override
  Future<void> signOut() async {
    _userId = null;
    _changes.add(null);
  }

  @override
  Future<ManagerProfile> loadCurrentProfile() async {
    if (restricted) {
      throw const ProfileAccessFailure(
        'No se pudieron verificar los permisos de esta cuenta.',
      );
    }
    return _managerProfile;
  }
}
