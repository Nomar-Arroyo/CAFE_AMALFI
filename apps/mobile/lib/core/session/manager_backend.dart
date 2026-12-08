import '../../features/manager/profile/manager_profile.dart';

abstract interface class ManagerBackend {
  String? get currentUserId;

  Stream<String?> get userIdChanges;

  Future<void> signInWithPassword({
    required String email,
    required String password,
  });

  Future<void> signOut();

  Future<ManagerProfile> loadCurrentProfile();
}

class AuthenticationFailure implements Exception {
  const AuthenticationFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class ProfileAccessFailure implements Exception {
  const ProfileAccessFailure(this.message);

  final String message;

  @override
  String toString() => message;
}
