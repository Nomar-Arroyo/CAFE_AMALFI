import 'package:amalfi_brand_assets/amalfi_brand_assets.dart';
import 'package:flutter/material.dart';

import '../../core/theme/amalfi_theme.dart';
import '../../core/widgets/amalfi_empty_state.dart';
import '../../core/widgets/preview_banner.dart';
import 'profile/manager_profile.dart';

enum ManagerDestination { inicio, ventas, inventario, reportes, mas }

class ManagerAppShell extends StatefulWidget {
  const ManagerAppShell({
    required this.profile,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.onSignOut,
    this.isPreview = false,
    super.key,
  });

  final ManagerProfile? profile;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final Future<void> Function() onSignOut;
  final bool isPreview;

  @override
  State<ManagerAppShell> createState() => _ManagerAppShellState();
}

class _ManagerAppShellState extends State<ManagerAppShell> {
  ManagerDestination _destination = ManagerDestination.inicio;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Image.asset(
        AmalfiBrandAssets.logo,
        height: 38,
        errorBuilder: (_, _, _) => const Text('Café Amalfi'),
      ),
      actions: [
        if (!widget.isPreview)
          IconButton(
            key: const Key('sign-out'),
            tooltip: 'Cerrar sesión',
            onPressed: () async => widget.onSignOut(),
            icon: const Icon(Icons.logout),
          ),
        IconButton(
          tooltip: widget.themeMode == ThemeMode.dark
              ? 'Activar tema claro'
              : 'Activar tema oscuro',
          onPressed: () => widget.onThemeModeChanged(
            widget.themeMode == ThemeMode.dark
                ? ThemeMode.light
                : ThemeMode.dark,
          ),
          icon: AmalfiIcon(
            name: widget.themeMode == ThemeMode.dark
                ? AmalfiIconName.sun
                : AmalfiIconName.moon,
            size: 22,
          ),
        ),
      ],
    ),
    body: Column(
      children: [
        if (widget.isPreview) const PreviewBanner(),
        Expanded(child: _buildDestination(context)),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _destination.index,
      onDestinationSelected: (index) {
        if (index == ManagerDestination.mas.index) {
          _openMore(context);
          return;
        }
        setState(() => _destination = ManagerDestination.values[index]);
      },
      destinations: const [
        NavigationDestination(
          key: Key('nav-inicio'),
          icon: AmalfiIcon(name: AmalfiIconName.dashboard),
          selectedIcon: AmalfiIcon(
            name: AmalfiIconName.dashboard,
            color: AmalfiColors.turquoiseDark,
          ),
          label: 'Inicio',
        ),
        NavigationDestination(
          key: Key('nav-ventas'),
          icon: AmalfiIcon(name: AmalfiIconName.receipt),
          selectedIcon: AmalfiIcon(
            name: AmalfiIconName.receipt,
            color: AmalfiColors.turquoiseDark,
          ),
          label: 'Ventas',
        ),
        NavigationDestination(
          key: Key('nav-inventario'),
          icon: AmalfiIcon(name: AmalfiIconName.inventory),
          selectedIcon: AmalfiIcon(
            name: AmalfiIconName.inventory,
            color: AmalfiColors.turquoiseDark,
          ),
          label: 'Inventario',
        ),
        NavigationDestination(
          key: Key('nav-reportes'),
          icon: AmalfiIcon(name: AmalfiIconName.reports),
          selectedIcon: AmalfiIcon(
            name: AmalfiIconName.reports,
            color: AmalfiColors.turquoiseDark,
          ),
          label: 'Reportes',
        ),
        NavigationDestination(
          key: Key('nav-mas'),
          icon: Icon(Icons.more_horiz),
          label: 'Más',
        ),
      ],
    ),
  );

  Widget _buildDestination(BuildContext context) => switch (_destination) {
    ManagerDestination.inicio => _DashboardPage(
      profile: widget.profile,
      isPreview: widget.isPreview,
    ),
    ManagerDestination.ventas => const _ModulePage(
      key: Key('sales-module'),
      title: 'Ventas',
      icon: Icons.receipt_long_outlined,
      message: 'El historial y los indicadores de ventas aparecerán aquí cuando exista una conexión de datos autorizada.',
    ),
    ManagerDestination.inventario => const _ModulePage(
      key: Key('inventory-module'),
      title: 'Inventario',
      icon: Icons.inventory_2_outlined,
      message: 'El catálogo, las existencias y los movimientos aparecerán aquí cuando esté disponible el inventario real.',
    ),
    ManagerDestination.reportes => const _ModulePage(
      key: Key('reports-module'),
      title: 'Reportes',
      icon: Icons.analytics_outlined,
      message: 'Los reportes y comparativas aparecerán cuando haya datos reales válidos. No se muestran cifras de demostración.',
    ),
    ManagerDestination.mas => _MorePage(
      profile: widget.profile,
      themeMode: widget.themeMode,
      onThemeModeChanged: widget.onThemeModeChanged,
      onSignOut: widget.onSignOut,
      isPreview: widget.isPreview,
    ),
  };

  Future<void> _openMore(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const AmalfiIcon(name: AmalfiIconName.users),
                title: const Text('Personal'),
                subtitle: const Text('Sin datos personales disponibles'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _destination = ManagerDestination.mas);
                  _showMoreDetail(context, 'Personal');
                },
              ),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('Perfil'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _destination = ManagerDestination.mas);
                },
              ),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('Preferencias'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _destination = ManagerDestination.mas);
                },
              ),
              ListTile(
                leading: const AmalfiIcon(name: AmalfiIconName.settings),
                title: const Text('Configuración'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _destination = ManagerDestination.mas);
                },
              ),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Información de la aplicación'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _destination = ManagerDestination.mas);
                  _showMoreDetail(context, 'Información de la aplicación');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showMoreDetail(BuildContext context, String title) {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(
          title == 'Personal'
              ? 'La información de personal permanece bloqueada hasta que exista una integración autorizada.'
              : 'Café Amalfi Mobile · Aplicación gerencial complementaria.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }
}

class _DashboardPage extends StatelessWidget {
  const _DashboardPage({required this.profile, required this.isPreview});

  final ManagerProfile? profile;
  final bool isPreview;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
    children: [
      Text(
        profile?.displayName ?? 'Bienvenido',
        key: const Key('profile-name'),
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      if (profile != null) ...[
        const SizedBox(height: 6),
        Text(
          profile!.organizationName,
          key: const Key('profile-organization'),
          style: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        if (profile!.branches.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            profile!.branches.map((branch) => branch.name).join(' · '),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ],
      const SizedBox(height: 22),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: const [
          _SummaryCard(title: 'Ventas', icon: Icons.payments_outlined),
          _SummaryCard(
            title: 'Caja',
            icon: Icons.account_balance_wallet_outlined,
          ),
          _SummaryCard(title: 'Inventario', icon: Icons.inventory_2_outlined),
        ],
      ),
      const SizedBox(height: 20),
      Card(
        child: AmalfiEmptyState(
          icon: Icons.notifications_none_outlined,
          title: 'Sin actividad reciente',
          message: isPreview
              ? 'Esta vista se presenta sin datos. La actividad real aparecerá después de integrar el backend.'
              : 'No hay actividad disponible o el módulo todavía no está integrado.',
        ),
      ),
    ],
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.title, required this.icon});

  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 156,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: AmalfiColors.turquoiseDark),
            const SizedBox(height: 10),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Sin datos',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ModulePage extends StatelessWidget {
  const _ModulePage({
    required this.title,
    required this.icon,
    required this.message,
    super.key,
  });

  final String title;
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(title, style: Theme.of(context).textTheme.headlineSmall),
        ),
      ),
      Expanded(
        child: AmalfiEmptyState(
          icon: icon,
          title: 'Sin información disponible',
          message: message,
        ),
      ),
    ],
  );
}

class _MorePage extends StatelessWidget {
  const _MorePage({
    required this.profile,
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.onSignOut,
    required this.isPreview,
  });

  final ManagerProfile? profile;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final Future<void> Function() onSignOut;
  final bool isPreview;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text('Más', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 16),
      Card(
        child: Column(
          children: [
            const ListTile(
              leading: AmalfiIcon(name: AmalfiIconName.users),
              title: Text('Personal'),
              subtitle: Text('Sin datos disponibles'),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('Perfil'),
              subtitle: Text(profile?.displayName ?? 'Vista sin sesión'),
            ),
            const Divider(height: 1),
            SwitchListTile(
              secondary: const Icon(Icons.dark_mode_outlined),
              title: const Text('Tema oscuro'),
              value: themeMode == ThemeMode.dark,
              onChanged: (enabled) => onThemeModeChanged(
                enabled ? ThemeMode.dark : ThemeMode.light,
              ),
            ),
            const Divider(height: 1),
            const ListTile(
              leading: AmalfiIcon(name: AmalfiIconName.settings),
              title: Text('Configuración'),
              subtitle: Text('Acciones críticas requieren conexión autorizada'),
            ),
            const Divider(height: 1),
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Información de la aplicación'),
              subtitle: Text('Café Amalfi Mobile'),
            ),
          ],
        ),
      ),
      if (!isPreview) ...[
        const SizedBox(height: 20),
        OutlinedButton(
          key: const Key('sign-out'),
          onPressed: onSignOut,
          child: const Text('Cerrar sesión'),
        ),
      ],
    ],
  );
}
