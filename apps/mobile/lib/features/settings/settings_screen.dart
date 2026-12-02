import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../config.dart';

/// Vista base de Ajustes (base estructural para #14 y #36).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    this.enableAiCapture = AppConfig.enableAiCapture,
  });

  final bool enableAiCapture;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final navigation = NavigationScope.of(context);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: const Text('Cuenta'),
          subtitle: Text(session.email ?? 'Sin correo registrado'),
        ),
        const ListTile(
          leading: Icon(Icons.lock_outline),
          title: Text('Privacidad local-first'),
          subtitle: Text(
            'Los datos clínicos se guardan solo en este dispositivo.',
          ),
        ),
        if (enableAiCapture)
          ListTile(
            leading: const Icon(Icons.tune),
            title: const Text('Configuración de IA'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).pushNamed(AppRoutes.aiSettings),
          ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Cerrar sesión'),
          onTap: () async {
            navigation.reset();
            await session.logout();
          },
        ),
      ],
    );
  }
}
