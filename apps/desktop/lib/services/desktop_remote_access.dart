import 'package:data_local/data_local.dart';

import '../desktop_state.dart';
import 'desktop_auth_service.dart';

// Local UI aliases are not backend permission codes.
const _requiredPermissions = <String, Set<String>>{
  'dashboard.view': {
    'org.read',
    'sales.read',
    'cash.read',
    'tables.read',
    'production.read',
  },
  'tables.manage': {
    'tables.read',
    'tables.manage',
    'production.send',
    'catalog.read',
  },
  'sales.create': {'sales.read', 'sales.create', 'catalog.read', 'cash.read'},
  'production.view': {'production.read'},
  'production.send': {'production.send'},
  'production.update': {'production.update'},
  'inventory.manage': {
    'inventory.read',
    'inventory.manage',
    'catalog.read',
    'catalog.manage',
  },
  'cash.manage': {'cash.read', 'cash.manage'},
  'reports.view': {'reports.read', 'sales.read'},
  'audit.view': {'audit.read'},
  'settings.manage': {
    'settings.read',
    'settings.manage',
    'profiles.read',
    'profiles.manage',
  },
  'profiles.manage': {'profiles.manage'},
};

String? remoteWorkspaceBlock(
  LocalDatabase database,
  DesktopAuthorization authorization,
) {
  final workspace = database.localWorkspace;
  if (workspace == null) {
    return 'Instalación remota bloqueada: falta un workspace local provisionado con los IDs reales. '
        'El asistente local genera otros IDs y no puede vincular esta cuenta de forma segura.';
  }
  if (database.isDemoMode ||
      !authorization.matchesWorkspace(
        organizationId: workspace.organizationId,
        branchId: workspace.branchId,
        profileId: workspace.profileId,
      )) {
    return 'Configuración bloqueada: empresa, sucursal o perfil local no coinciden con la autorización remota. '
        'No se enviarán datos ni se crearán permisos locales.';
  }
  final profiles = database.getLocalProfiles().where(
    (profile) => profile.id == authorization.profileId,
  );
  if (profiles.isEmpty || profiles.any((profile) => !profile.hasPin)) {
    return 'Configuración bloqueada: se requiere el perfil local existente con PIN, sin crear un administrador nuevo.';
  }
  // Local operation grants must not bypass narrower remote authorization.
  for (final entry in _requiredPermissions.entries) {
    if (database.hasPermission(entry.key) &&
        !authorization.permissions.containsAll(entry.value)) {
      return 'Configuración bloqueada: los permisos locales exceden los permisos remotos verificados.';
    }
  }
  if (authorization.terminalBranches[workspace.terminalId] !=
          workspace.branchId ||
      authorization.warehouseBranches[workspace.warehouseId] !=
          workspace.branchId ||
      authorization.cashRegisterBranches[workspace.cashRegisterId] !=
          workspace.branchId) {
    return 'Configuración bloqueada: terminal, almacén o caja no coinciden con recursos remotos activos y autorizados.';
  }
  if (remoteModules(database, authorization).isEmpty) {
    return 'Configuración bloqueada: no hay módulos de escritorio autorizados.';
  }
  return null;
}

Set<DesktopModule> remoteModules(
  LocalDatabase database,
  DesktopAuthorization authorization,
) {
  const modules = {
    'dashboard.view': DesktopModule.dashboard,
    'tables.manage': DesktopModule.tables,
    'sales.create': DesktopModule.pos,
    'production.view': DesktopModule.orders,
    'inventory.manage': DesktopModule.inventory,
    'cash.manage': DesktopModule.cash,
    'reports.view': DesktopModule.reports,
    'audit.view': DesktopModule.audit,
    'settings.manage': DesktopModule.settings,
  };
  return {
    for (final entry in modules.entries)
      if (database.hasPermission(entry.key) &&
          authorization.permissions.containsAll(
            _requiredPermissions[entry.key]!,
          ))
        entry.value,
  };
}

bool remoteRuntimeAllowed(LocalDatabase database, DesktopAuthService auth) {
  final authorization = auth.authorization;
  if (authorization == null ||
      remoteWorkspaceBlock(database, authorization) != null ||
      database.activeProfileSessionId == null) {
    return false;
  }
  try {
    final permission = _requiredPermissions.keys.firstWhere(
      database.hasPermission,
    );
    database.requireCurrentPermission(permission);
    return true;
  } catch (_) {
    return false;
  }
}
