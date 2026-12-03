import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';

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
    final themeController = ThemeScope.maybeOf(context);
    final scheme = Theme.of(context).colorScheme;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSpacing.contentMaxWidth),
        child: ListView(
          padding: AppSpacing.screenPadding,
          children: [
            if (themeController != null) ...[
              const AppSectionHeader(title: 'Apariencia'),
              AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: ThemeAppearancePicker(
                  themeMode: themeController.themeMode,
                  palette: themeController.palette,
                  onThemeModeChanged: themeController.setThemeMode,
                  onPaletteChanged: themeController.setPalette,
                ),
              ),
              const SizedBox(height: AppSpacing.sectionGap),
            ],
            const AppSectionHeader(title: 'Cuenta y privacidad'),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.person_outline),
                    title: const Text('Cuenta'),
                    subtitle: Text(session.email ?? 'Sin correo registrado'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        Navigator.of(context).pushNamed(AppRoutes.account),
                  ),
                  const Divider(),
                  const ListTile(
                    dense: true,
                    leading: Icon(Icons.lock_outline),
                    title: Text('Privacidad local-first'),
                    subtitle: Text(
                      'Los datos clínicos se guardan solo en este dispositivo.',
                    ),
                  ),
                  if (enableAiCapture) ...[
                    const Divider(),
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.tune),
                      title: const Text('Configuración de IA'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          Navigator.of(context).pushNamed(AppRoutes.aiSettings),
                    ),
                  ],
                  const Divider(),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.logout, color: scheme.error),
                    title: Text(
                      'Cerrar sesión',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    onTap: () async {
                      navigation.reset();
                      await session.logout();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
