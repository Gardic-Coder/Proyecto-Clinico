import 'package:flutter/material.dart';

import '../design_system/theme/app_theme.dart';
import '../design_system/tokens/app_colors.dart';
import '../design_system/tokens/app_platform_tokens.dart';
import '../design_system/tokens/app_spacing.dart';
import '../design_system/widgets/app_inline_banner.dart';
import '../design_system/widgets/app_responsive_layout.dart';
import '../design_system/widgets/app_section_card.dart';
import '../design_system/widgets/app_status_chip.dart';
import '../design_system/widgets/mednexo_brand_wordmark.dart';
import '../platform/platform_backend.dart';
import '../platform/platform_capabilities.dart';

/// Shell de la PWA de MedNexo (#248a, #249).
///
/// Compila de forma 100 % independiente de `dart:io`, SQLCipher y plugins
/// nativos. Soporta tema claro/oscuro, safe areas, historial del navegador y
/// aviso explícito de que el contenido clínico requiere sincronización en nube
/// cifrada ZK.
class MedNexoWebShell extends StatelessWidget {
  const MedNexoWebShell({
    super.key,
    this.backend,
    this.themeMode = ThemeMode.system,
    this.palette = MedNexoPalette.clinicalTeal,
    this.isOnline = true,
    this.initialRoute,
  });

  final PlatformBackend? backend;
  final ThemeMode themeMode;
  final MedNexoPalette palette;
  final bool isOnline;
  final String? initialRoute;

  static const _capabilities = PlatformCapabilities.web;

  @override
  Widget build(BuildContext context) {
    final lightTheme = AppTheme.build(
      palette: palette,
      brightness: Brightness.light,
    );
    final darkTheme = AppTheme.build(
      palette: palette,
      brightness: Brightness.dark,
    );

    return MaterialApp(
      title: 'MedNexo — PWA',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: themeMode,
      initialRoute: initialRoute ?? '/',
      onGenerateRoute: (settings) {
        final routeName = settings.name ?? '/';
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => _WebShellBody(
            backend: backend,
            capabilities: _capabilities,
            isOnline: isOnline,
            currentPath: routeName,
          ),
        );
      },
    );
  }
}

class _WebShellBody extends StatelessWidget {
  const _WebShellBody({
    required this.backend,
    required this.capabilities,
    required this.isOnline,
    required this.currentPath,
  });

  final PlatformBackend? backend;
  final PlatformCapabilities capabilities;
  final bool isOnline;
  final String currentPath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final physics = AppPlatformTokens.scrollPhysics(theme.platform);

    return Scaffold(
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 260,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      scheme.primaryContainer.withValues(
                        alpha: isDark ? 0.22 : 0.45,
                      ),
                      scheme.primaryContainer.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AppResponsiveLayout(
            child: Center(
              child: SingleChildScrollView(
                physics: physics,
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                child: AppSectionCard(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: MedNexoBrandWordmark(
                              markSize: 44,
                              showSubtitle: true,
                              subtitle: 'Asistente clínico · PWA',
                            ),
                          ),
                          AppStatusChip(
                            label: isOnline ? 'Nube ZK' : 'Sin conexión',
                            icon: isOnline
                                ? Icons.cloud_done_outlined
                                : Icons.cloud_off_outlined,
                            tone: isOnline
                                ? AppStatusTone.success
                                : AppStatusTone.warning,
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      AppInlineBanner(
                        key: const ValueKey('pwa_cloud_requirement_banner'),
                        message: isOnline
                            ? 'El app shell está listo. Tus notas clínicas se cifran '
                                'de extremo a extremo en la nube ZK y nunca se '
                                'cachean en claro en el navegador.'
                            : 'Sin conexión: el app shell carga offline, pero el '
                                'contenido clínico requiere conexión a la nube cifrada.',
                        tone: isOnline
                            ? AppBannerTone.info
                            : AppBannerTone.warning,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        'PWA en preparación',
                        style: theme.textTheme.headlineMedium,
                      ),
                      const SizedBox(height: AppSpacing.xs + 2),
                      Text(
                        'Target web aislado sin SQLCipher, ML Kit, sherpa_onnx ni '
                        'dart:io. Compatible con instalación en Chrome y Safari iOS.',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.45,
                        ),
                      ),
                      if (currentPath != '/') ...[
                        const SizedBox(height: AppSpacing.sm),
                        AppStatusChip(
                          label: 'Ruta activa: $currentPath',
                          icon: Icons.link_outlined,
                          tone: AppStatusTone.neutral,
                        ),
                      ],
                      const SizedBox(height: AppSpacing.xl),
                      const Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _CapabilityChip(
                            icon: Icons.cloud_outlined,
                            label: 'IA en servidor',
                          ),
                          _CapabilityChip(
                            icon: Icons.lock_outline,
                            label: 'Nube cifrada ZK',
                          ),
                          _CapabilityChip(
                            icon: Icons.block_outlined,
                            label: 'Sin IA local',
                          ),
                          _CapabilityChip(
                            icon: Icons.storage_outlined,
                            label: 'Sin SQLCipher',
                          ),
                          _CapabilityChip(
                            icon: Icons.enhanced_encryption_outlined,
                            label: 'Caché cifrada',
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      AppSectionCard(
                        elevated: false,
                        backgroundColor: scheme.surfaceContainer,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.sm,
                        ),
                        child: Column(
                          children: [
                            _CapabilityRow(
                              label: 'IA local',
                              value: capabilities.localAi,
                            ),
                            const Divider(),
                            _CapabilityRow(
                              label: 'IA de servidor',
                              value: capabilities.serverAi,
                            ),
                            const Divider(),
                            _CapabilityRow(
                              label: 'BD local cifrada',
                              value: capabilities.localDb,
                            ),
                            const Divider(),
                            _CapabilityRow(
                              label: 'Sync cifrada',
                              value: capabilities.cloudSync,
                            ),
                            const Divider(),
                            _CapabilityRow(
                              label: 'DLC Offline Plus',
                              value: capabilities.dlc,
                            ),
                            const Divider(),
                            _CapabilityRow(
                              label: 'Grabación en background',
                              value: capabilities.backgroundRecording,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        'Plataforma: ${backend?.name ?? 'web'} · '
                        'Service worker limitado al app shell (cero PHI en CacheStorage).',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CapabilityChip extends StatelessWidget {
  const _CapabilityChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Chip(
      avatar: Icon(icon, size: 18, color: theme.colorScheme.primary),
      label: Text(label),
      side: BorderSide(color: theme.colorScheme.outlineVariant),
      backgroundColor: theme.colorScheme.surface,
    );
  }
}

class _CapabilityRow extends StatelessWidget {
  const _CapabilityRow({required this.label, required this.value});

  final String label;
  final bool value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            value ? Icons.check_circle_outline : Icons.remove_circle_outline,
            size: 18,
            color: value
                ? theme.colorScheme.primary
                : theme.colorScheme.outline,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          Text(
            value ? 'Sí' : 'No',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: value
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}
