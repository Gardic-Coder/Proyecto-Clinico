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
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          children: [
            if (themeController != null) ...[
              const AppSectionHeader(title: 'Apariencia'),
              AppSectionCard(
                padding: AppSpacing.cardCompactPadding,
                child: ThemeAppearancePicker(
                  themeMode: themeController.themeMode,
                  palette: themeController.palette,
                  onThemeModeChanged: themeController.setThemeMode,
                  onPaletteChanged: themeController.setPalette,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            const AppSectionHeader(title: 'Cuenta y privacidad'),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: const Icon(Icons.person_outline),
                    title: const Text('Cuenta'),
                    subtitle: Text(session.email ?? 'Sin correo registrado'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        Navigator.of(context).pushNamed(AppRoutes.account),
                  ),
                  const Divider(),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('Privacidad y datos'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context)
                        .pushNamed(AppRoutes.privacySettings),
                  ),
                  const Divider(),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: const Icon(Icons.storage_outlined),
                    title: const Text('Almacenamiento local'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context)
                        .pushNamed(AppRoutes.storageSettings),
                  ),
                  if (enableAiCapture) ...[
                    const Divider(),
                    ListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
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
                    visualDensity: VisualDensity.compact,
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
