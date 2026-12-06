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
    final dlc = DlcScope.maybeOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);

    final emailText = session.email ?? 'Sin correo registrado';
    final initial = session.email != null && session.email!.trim().isNotEmpty
        ? session.email!.trim()[0].toUpperCase()
        : 'M';

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSpacing.contentMaxWidth),
        child: ListView(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          children: [
            if (themeController != null) ...[
              const AppSectionHeader(
                title: 'Apariencia',
                icon: Icons.palette_outlined,
              ),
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
            const AppSectionHeader(
              title: 'Cuenta y privacidad',
              icon: Icons.shield_outlined,
            ),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: CircleAvatar(
                      radius: 17,
                      backgroundColor: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                      child: Text(
                        initial,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    title: Row(
                      children: [
                        const Text('Cuenta'),
                        const SizedBox(width: AppSpacing.xs),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xs,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: semantic.successContainer,
                              borderRadius: AppRadius.pillAll,
                            ),
                            child: Text(
                              'Cifrado local',
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: semantic.onSuccessContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      emailText,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        Navigator.of(context).pushNamed(AppRoutes.account),
                  ),
                  const Divider(),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: const AppIconBadge(
                      icon: Icons.lock_outline,
                      size: 32,
                      iconSize: 17,
                    ),
                    title: const Text('Privacidad y datos'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context)
                        .pushNamed(AppRoutes.privacySettings),
                  ),
                  const Divider(),
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: const AppIconBadge(
                      icon: Icons.storage_outlined,
                      size: 32,
                      iconSize: 17,
                    ),
                    title: const Text('Almacenamiento local'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context)
                        .pushNamed(AppRoutes.storageSettings),
                  ),
                  if (dlc != null && dlc.isSupported) ...[
                    const Divider(),
                    ListTile(
                      key: const ValueKey('settings_ai_pro_dlc_tile'),
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      leading: Icon(
                        dlc.isProActive
                            ? Icons.auto_awesome
                            : Icons.download_for_offline_outlined,
                        color: dlc.isProActive ? scheme.primary : null,
                      ),
                      title: const Text('IA Local (Modo Pro)'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            dlc.isBusy
                                ? '${(dlc.progress * 100).toStringAsFixed(0)}%'
                                : dlc.isProActive
                                    ? 'Pro'
                                    : 'Lite',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: dlc.isProActive
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                      onTap: () => Navigator.of(context)
                          .pushNamed(AppRoutes.aiProDlc),
                    ),
                  ],
                  if (enableAiCapture) ...[
                    const Divider(),
                    ListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      leading: const AppIconBadge(
                        icon: Icons.tune,
                        size: 32,
                        iconSize: 17,
                      ),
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
                    leading: AppIconBadge(
                      icon: Icons.logout,
                      size: 32,
                      iconSize: 17,
                      backgroundColor: scheme.errorContainer,
                      foregroundColor: scheme.onErrorContainer,
                      borderColor: scheme.error.withValues(alpha: 0.2),
                    ),
                    title: Text(
                      'Cerrar sesión',
                      style: theme.textTheme.bodyMedium?.copyWith(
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
