class BranchAccess {
  const BranchAccess({
    required this.name,
    required this.code,
    required this.status,
  });

  final String name;
  final String code;
  final String status;
}

class ManagerProfile {
  const ManagerProfile({
    required this.displayName,
    required this.organizationName,
    required this.roleCodes,
    required this.roleNames,
    required this.permissionCodes,
    required this.branches,
  });

  final String displayName;
  final String organizationName;
  final Set<String> roleCodes;
  final Set<String> roleNames;
  final Set<String> permissionCodes;
  final List<BranchAccess> branches;

  bool get canAccessManagerHome =>
      permissionCodes.containsAll({'org.read', 'settings.read'});
}
