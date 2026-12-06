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
            vertical: AppSpacing.sm,
          ),
          children: [
            AppSectionCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.account),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: scheme.primaryContainer,
                    foregroundColor: scheme.onPrimaryContainer,
                    child: Text(
                      initial,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Cuenta',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: semantic.successContainer,
                                borderRadius: AppRadius.pillAll,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.lock_outline,
                                    size: 11,
                                    color: semantic.onSuccessContainer,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    'Cifrado local',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: semantic.onSuccessContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          emailText,
                          style: theme.textTheme.bodySmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(
                    Icons.chevron_right,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (themeController != null) ...[
              const AppSectionHeader(
                title: 'Apariencia',
                icon: Icons.palette_outlined,
              ),
              AppSectionCard(
                padding: AppSpacing.cardPadding,
                child: ThemeAppearancePicker(
                  themeMode: themeController.themeMode,
                  palette: themeController.palette,
                  onThemeModeChanged: themeController.setThemeMode,
                  onPaletteChanged: themeController.setPalette,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            const AppSectionHeader(
              title: 'Privacidad y dispositivo',
              icon: Icons.shield_outlined,
            ),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const AppIconBadge(
                      icon: Icons.lock_outline,
                      size: 36,
                      iconSize: 18,
                    ),
                    title: const Text('Privacidad y datos'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context)
                        .pushNamed(AppRoutes.privacySettings),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const AppIconBadge(
                      icon: Icons.storage_outlined,
                      size: 36,
                      iconSize: 18,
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
                      leading: const AppIconBadge(
                        icon: Icons.tune,
                        size: 36,
                        iconSize: 18,
                      ),
                      title: const Text('Configuración de IA'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          Navigator.of(context).pushNamed(AppRoutes.aiSettings),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            AppSectionCard(
              padding: EdgeInsets.zero,
              borderColor: scheme.error.withValues(alpha: 0.25),
              child: ListTile(
                leading: AppIconBadge(
                  icon: Icons.logout,
                  size: 36,
                  iconSize: 18,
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
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
        ),
      ),
    );
  }
}
