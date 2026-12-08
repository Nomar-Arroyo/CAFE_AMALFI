import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/manager/profile/manager_profile.dart';
import 'manager_backend.dart';

class SupabaseManagerBackend implements ManagerBackend {
  SupabaseManagerBackend(this._client);

  final SupabaseClient _client;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  Stream<String?> get userIdChanges =>
      _client.auth.onAuthStateChange.map((state) => state.session?.user.id);

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    try {
      await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
    } on AuthException {
      throw const AuthenticationFailure(
        'No se pudo iniciar sesión. Verifica tus credenciales e inténtalo de nuevo.',
      );
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _client.auth.signOut();
    } on AuthException {
      throw const AuthenticationFailure(
        'No se pudo cerrar la sesión. Inténtalo de nuevo.',
      );
    }
  }

  @override
  Future<ManagerProfile> loadCurrentProfile() async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw const ProfileAccessFailure(
        'La sesión no está autenticada. Inicia sesión nuevamente.',
      );
    }

    final profile = await _client
        .from('profiles')
        .select('id,organization_id,display_name,status,deleted_at')
        .eq('id', user.id)
        .maybeSingle();

    if (profile == null) {
      throw const ProfileAccessFailure(
        'La cuenta no tiene un perfil habilitado para la aplicación gerencial.',
      );
    }
    if (profile['status'] != 'active' || profile['deleted_at'] != null) {
      throw const ProfileAccessFailure(
        'El perfil está inactivo. Contacta al administrador de Café Amalfi.',
      );
    }

    final organizationId = profile['organization_id'] as String;
    final organization = await _client
        .from('organizations')
        .select('id,name,status')
        .eq('id', organizationId)
        .maybeSingle();

    if (organization == null || organization['status'] != 'active') {
      throw const ProfileAccessFailure(
        'La organización no está disponible para esta cuenta.',
      );
    }

    final assignments = await _client
        .from('profile_roles')
        .select('role_id')
        .eq('profile_id', user.id)
        .eq('organization_id', organizationId);
    final roleIds = assignments
        .map((row) => row['role_id'] as String)
        .toSet()
        .toList();

    if (roleIds.isEmpty) {
      throw const ProfileAccessFailure(
        'No se pudo verificar un rol autorizado para esta cuenta.',
      );
    }

    final roleRows = await _client
        .from('roles')
        .select('id,code,name')
        .inFilter('id', roleIds);
    if (roleRows.length != roleIds.length) {
      throw const ProfileAccessFailure(
        'No se pudieron verificar los permisos gerenciales de esta cuenta.',
      );
    }

    final rolePermissions = await _client
        .from('role_permissions')
        .select('permission_id')
        .inFilter('role_id', roleIds);
    final permissionIds = rolePermissions
        .map((row) => row['permission_id'] as String)
        .toSet()
        .toList();

    if (permissionIds.isEmpty) {
      throw const ProfileAccessFailure(
        'No se pudieron verificar los permisos gerenciales de esta cuenta.',
      );
    }

    final permissionRows = await _client
        .from('permissions')
        .select('id,code')
        .inFilter('id', permissionIds);
    if (permissionRows.length != permissionIds.length) {
      throw const ProfileAccessFailure(
        'No se pudieron verificar todos los permisos de esta cuenta.',
      );
    }

    final roleCodes = roleRows.map((row) => row['code'] as String).toSet();
    final roleNames = roleRows.map((row) => row['name'] as String).toSet();
    final permissions = permissionRows
        .map((row) => row['code'] as String)
        .toSet();
    final requiredPermissions = {'org.read', 'settings.read'};

    if (!permissions.containsAll(requiredPermissions)) {
      throw const ProfileAccessFailure(
        'Esta cuenta no tiene los permisos requeridos para el área gerencial.',
      );
    }

    final branchAssignments = await _client
        .from('profile_branches')
        .select('branch_id')
        .eq('profile_id', user.id)
        .eq('organization_id', organizationId);
    final branchIds = branchAssignments
        .map((row) => row['branch_id'] as String)
        .toSet()
        .toList();
    final branchRows = branchIds.isEmpty
        ? <Map<String, dynamic>>[]
        : await _client
              .from('branches')
              .select('id,name,code,status')
              .inFilter('id', branchIds)
              .eq('organization_id', organizationId);

    if (branchRows.length != branchIds.length) {
      throw const ProfileAccessFailure(
        'No se pudo verificar el alcance de sucursales de esta cuenta.',
      );
    }

    return ManagerProfile(
      displayName: profile['display_name'] as String,
      organizationName: organization['name'] as String,
      roleCodes: roleCodes,
      roleNames: roleNames,
      permissionCodes: permissions,
      branches: branchRows
          .map(
            (row) => BranchAccess(
              name: row['name'] as String,
              code: row['code'] as String,
              status: row['status'] as String,
            ),
          )
          .toList(),
    );
  }
}
