import 'package:flutter/material.dart';

import '../../../core/session/manager_backend.dart';
import 'manager_profile.dart';

class ManagerHomeScreen extends StatefulWidget {
  const ManagerHomeScreen({
    required this.profile,
    required this.onSignOut,
    super.key,
  });

  final ManagerProfile profile;
  final Future<void> Function() onSignOut;

  @override
  State<ManagerHomeScreen> createState() => _ManagerHomeScreenState();
}

class _ManagerHomeScreenState extends State<ManagerHomeScreen> {
  bool _isSigningOut = false;
  String? _errorMessage;

  Future<void> _signOut() async {
    setState(() {
      _isSigningOut = true;
      _errorMessage = null;
    });
    try {
      await widget.onSignOut();
    } on AuthenticationFailure catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isSigningOut = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Café Amalfi'),
      actions: [
        IconButton(
          key: const Key('sign-out'),
          tooltip: 'Cerrar sesión',
          onPressed: _isSigningOut ? null : _signOut,
          icon: const Icon(Icons.logout),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Panel gerencial',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.profile.displayName,
                  key: const Key('profile-name'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  widget.profile.organizationName,
                  key: const Key('profile-organization'),
                ),
                const SizedBox(height: 16),
                Text('Rol: ${widget.profile.roleNames.join(', ')}'),
                const SizedBox(height: 12),
                Text('Sucursales autorizadas:'),
                if (widget.profile.branches.isEmpty)
                  const Text('Sin sucursales asignadas.')
                else
                  ...widget.profile.branches.map(
                    (branch) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.storefront),
                      title: Text(branch.name),
                      subtitle: Text('${branch.code} · ${branch.status}'),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Permisos verificados: '
                  '${widget.profile.permissionCodes.length}',
                ),
              ],
            ),
          ),
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          Text(
            _errorMessage!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'El backend valida cada consulta según tus permisos y sucursales.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}
