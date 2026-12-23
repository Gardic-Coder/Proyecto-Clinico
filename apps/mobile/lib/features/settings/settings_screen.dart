import 'package:flutter/material.dart';

import '../../ai/dlc/dlc_manager.dart';
import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';
import '../updates/app_update_controller.dart';
import '../updates/app_update_models.dart';
import 'app_icon_service.dart';

/// Vista de Ajustes: actualizaciones OTA Android, modo de IA local
/// (Normal/Lite vs Pro), apariencia, cuenta y privacidad.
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
    final privacy = PrivacySettingsScope.maybeOf(context);
    final dlc = DlcScope.maybeOf(context);
    final appUpdate = AppUpdateScope.maybeOf(context);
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
            if (appUpdate != null &&
                appUpdate.isSupported &&
                (appUpdate.hasUpdate ||
                    appUpdate.status == AppUpdateStatus.error)) ...[
              _OtaUpdateBannerCard(controller: appUpdate),
              const SizedBox(height: AppSpacing.sm),
            ],
            if (dlc != null && dlc.isSupported) ...[
              const AppSectionHeader(
                title: 'Modo de IA local',
                icon: Icons.auto_awesome_outlined,
              ),
              _AiModeToggleCard(dlc: dlc),
              const SizedBox(height: AppSpacing.sm),
            ],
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
              title: 'Icono de la app',
              icon: Icons.apps_rounded,
            ),
            const _AppIconPickerCard(),
            const SizedBox(height: AppSpacing.sm),
            if (privacy != null) ...[
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: SwitchListTile(
                  key: const ValueKey('settings_beta_telemetry_switch'),
                  dense: true,
                  value: privacy.analyticsOptIn,
                  onChanged: privacy.setAnalyticsOptIn,
                  title: const Text('Telemetría beta (anónima)'),
                  subtitle: const Text(
                    'Envía qué icono eliges para mejorar la app. Sin datos clínicos ni de pacientes.',
                  ),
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
                  if (appUpdate != null && appUpdate.isSupported) ...[
                    const Divider(),
                    ListTile(
                      key: const ValueKey('settings_check_updates_tile'),
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      leading: const AppIconBadge(
                        icon: Icons.system_update_outlined,
                        size: 32,
                        iconSize: 17,
                      ),
                      title: const Text('Buscar actualizaciones'),
                      subtitle: Text(
                        _updateSubtitle(appUpdate),
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: appUpdate.status == AppUpdateStatus.checking
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right),
                      onTap: appUpdate.isBusy
                          ? null
                          : () => appUpdate.checkForUpdate(silent: false),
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
                    key: const ValueKey('settings_about_tile'),
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: const AppIconBadge(
                      icon: Icons.info_outline_rounded,
                      size: 32,
                      iconSize: 17,
                    ),
                    title: const Text('Acerca de MedNexo'),
                    subtitle: const Text('Identidad, versión y licencias'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showMedNexoAboutDialog(context),
                  ),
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
            const SizedBox(height: AppSpacing.md),
          ],
        ),
      ),
    );
  }

  static String _updateSubtitle(AppUpdateController controller) {
    final installed = controller.installed?.displayLabel;
    return switch (controller.status) {
      AppUpdateStatus.checking => 'Comprobando nueva versión...',
      AppUpdateStatus.upToDate =>
        installed != null ? 'Actualizada · $installed' : 'Tienes la última versión',
      AppUpdateStatus.available =>
        'Nueva versión ${controller.availableRelease?.displayLabel ?? ''} disponible',
      AppUpdateStatus.downloading =>
        'Descargando ${(controller.progress * 100).toStringAsFixed(0)}%...',
      AppUpdateStatus.verifying => 'Verificando firma SHA-256...',
      AppUpdateStatus.permissionRequired =>
        'Autoriza instalar actualizaciones en Android',
      AppUpdateStatus.installing => 'Abriendo instalador...',
      AppUpdateStatus.error => 'Toca para reintentar',
      _ => installed != null ? 'Versión actual: $installed' : 'Canal Beta Android',
    };
  }
}

class _AiModeToggleCard extends StatelessWidget {
  const _AiModeToggleCard({required this.dlc});

  final DlcManager dlc;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isPro = dlc.isProActive;

    return AppSectionCard(
      key: const ValueKey('settings_ai_pro_dlc_tile'),
      padding: AppSpacing.cardCompactPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedButton<bool>(
                  key: const ValueKey('settings_ai_mode_segmented'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment<bool>(
                      value: false,
                      label: Text('Normal (Lite)'),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      label: Text('Pro (IA Local)'),
                    ),
                  ],
                  selected: {isPro},
                  onSelectionChanged: (selection) async {
                    final wantPro = selection.first;
                    if (!wantPro) {
                      await dlc.setProModeEnabled(false);
                      return;
                    }
                    if (dlc.isInstalled) {
                      await dlc.setProModeEnabled(true);
                    } else if (context.mounted) {
                      await Navigator.of(context).pushNamed(AppRoutes.aiProDlc);
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Row(
            children: [
              Expanded(
                child: Text(
                  dlc.isBusy
                      ? 'Descargando paquete Pro (${(dlc.progress * 100).toStringAsFixed(0)}%)...'
                      : isPro
                          ? 'Modelos locales e5-small + CIE-10 activos en este dispositivo.'
                          : dlc.isInstalled
                              ? 'Modo heurístico rápido activo. Toca Pro para reactivar IA local.'
                              : 'Modo heurístico rápido. Descarga el paquete Pro para activar IA local.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.of(context).pushNamed(AppRoutes.aiProDlc),
                child: Text(dlc.isInstalled ? 'Gestionar' : 'Instalar Pro'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AppIconPickerCard extends StatefulWidget {
  const _AppIconPickerCard();

  @override
  State<_AppIconPickerCard> createState() => _AppIconPickerCardState();
}

class _AppIconPickerCardState extends State<_AppIconPickerCard> {
  final _service = AppIconService();
  AppIconOption _selected = AppIconOption.optionA;
  bool _switching = false;

  @override
  void initState() {
    super.initState();
    _loadCurrent();
  }

  Future<void> _loadCurrent() async {
    final active = await _service.loadActiveIcon();
    if (!mounted) return;
    setState(() => _selected = active);
  }

  Future<void> _selectIcon(AppIconOption option) async {
    if (_switching || _selected == option) return;
    setState(() => _switching = true);
    final ok = await _service.setActiveIcon(option);
    if (!mounted) return;

    if (ok) {
      setState(() => _selected = option);
      final session = SessionScope.of(context);
      final privacy = PrivacySettingsScope.maybeOf(context);
      final appUpdate = AppUpdateScope.maybeOf(context);
      await _service.sendIconTelemetry(
        option: option,
        session: session,
        privacy: privacy,
        installedVersion: appUpdate?.installed,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'Icono cambiado a "${option.label}". Puede tardar unos segundos en actualizarse en tu pantalla de inicio.',
              ),
            ),
          );
      }
    }
    if (mounted) setState(() => _switching = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppSectionCard(
      key: const ValueKey('settings_app_icon_picker'),
      padding: AppSpacing.cardCompactPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Elige tu icono favorito para la pantalla de inicio:',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (final option in AppIconOption.values) ...[
                Expanded(
                  child: InkWell(
                    key: ValueKey('app_icon_option_${option.id}'),
                    borderRadius: AppRadius.mdAll,
                    onTap: _switching ? null : () => _selectIcon(option),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.xs + 2,
                        horizontal: AppSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: _selected == option
                            ? scheme.primaryContainer.withValues(alpha: 0.5)
                            : scheme.surfaceContainerLow,
                        borderRadius: AppRadius.mdAll,
                        border: Border.all(
                          color: _selected == option
                              ? scheme.primary
                              : scheme.outlineVariant,
                          width: _selected == option ? 1.8 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.asset(
                                  option.assetPath,
                                  width: 54,
                                  height: 54,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              if (_selected == option)
                                Positioned(
                                  right: -4,
                                  top: -4,
                                  child: CircleAvatar(
                                    radius: 10,
                                    backgroundColor: scheme.primary,
                                    foregroundColor: scheme.onPrimary,
                                    child: const Icon(Icons.check, size: 13),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            option.label,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: _selected == option
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: _selected == option
                                  ? scheme.primary
                                  : scheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (option != AppIconOption.values.last)
                  const SizedBox(width: AppSpacing.xs + 2),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _OtaUpdateBannerCard extends StatelessWidget {
  const _OtaUpdateBannerCard({required this.controller});

  final AppUpdateController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final release = controller.availableRelease;
    final status = controller.status;

    return Container(
      key: const ValueKey('ota_update_banner_card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: AppRadius.mdAll,
        border: Border.all(
          color: status == AppUpdateStatus.error ? scheme.error : scheme.primary,
          width: 1.4,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppIconBadge(
                icon: status == AppUpdateStatus.error
                    ? Icons.error_outline
                    : Icons.download_rounded,
                size: 38,
                iconSize: 20,
                backgroundColor: status == AppUpdateStatus.error
                    ? scheme.errorContainer
                    : scheme.primaryContainer,
                foregroundColor: status == AppUpdateStatus.error
                    ? scheme.onErrorContainer
                    : scheme.onPrimaryContainer,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status == AppUpdateStatus.error
                          ? 'Error al actualizar'
                          : 'Actualización disponible · ${release?.versionName ?? ''}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (controller.installed != null)
                      Text(
                        'Versión actual: ${controller.installed!.displayLabel} · Beta Android',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (status == AppUpdateStatus.error && controller.error != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              controller.error!,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          ] else if (release != null && release.releaseNotes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              release.releaseNotes,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (status == AppUpdateStatus.downloading ||
              status == AppUpdateStatus.verifying) ...[
            const SizedBox(height: AppSpacing.sm),
            LinearProgressIndicator(
              value: status == AppUpdateStatus.downloading &&
                      controller.progress > 0
                  ? controller.progress
                  : null,
            ),
            const SizedBox(height: 4),
            Text(
              status == AppUpdateStatus.verifying
                  ? 'Verificando integridad SHA-256...'
                  : 'Descargando APK (${(controller.progress * 100).toStringAsFixed(0)}%)...',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          if (status == AppUpdateStatus.permissionRequired)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: controller.openInstallPermissionSettings,
                    child: const Text('Habilitar permiso'),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: FilledButton(
                    onPressed: controller.retryInstallAfterPermission,
                    child: const Text('Instalar ahora'),
                  ),
                ),
              ],
            )
          else
            FilledButton.icon(
              key: const ValueKey('ota_download_install_button'),
              onPressed: controller.isBusy
                  ? null
                  : (status == AppUpdateStatus.error
                      ? () => controller.checkForUpdate(silent: false)
                      : controller.downloadAndInstall),
              icon: const Icon(Icons.download_outlined, size: 18),
              label: Text(
                status == AppUpdateStatus.error
                    ? 'Reintentar'
                    : 'Descargar e instalar APK',
              ),
            ),
        ],
      ),
    );
  }
}
