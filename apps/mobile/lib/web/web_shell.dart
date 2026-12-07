import 'package:flutter/material.dart';

import '../design_system/theme/app_theme.dart';
import '../design_system/tokens/app_colors.dart';
import '../design_system/tokens/app_platform_tokens.dart';
import '../design_system/tokens/app_radius.dart';
import '../design_system/tokens/app_spacing.dart';
import '../design_system/widgets/app_icon_badge.dart';
import '../design_system/widgets/app_section_card.dart';
import '../platform/platform_backend.dart';
import '../platform/platform_capabilities.dart';

/// Shell mínimo de la PWA.
///
/// Esta pantalla existe para validar el target web y la selección condicional
/// de bootstrap (#248a). Soporta tema claro/oscuro y tokens de plataforma (#154).
class MedNexoWebShell extends StatelessWidget {
  const MedNexoWebShell({
    super.key,
    this.backend,
    this.themeMode = ThemeMode.system,
    this.palette = MedNexoPalette.clinicalTeal,
  });

  final PlatformBackend? backend;
  final ThemeMode themeMode;
  final MedNexoPalette palette;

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
      home: _WebShellBody(
        backend: backend,
        capabilities: _capabilities,
      ),
    );
  }
}

class _WebShellBody extends StatelessWidget {
  const _WebShellBody({
    required this.backend,
    required this.capabilities,
  });

  final PlatformBackend? backend;
  final PlatformCapabilities capabilities;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final maxWidth = AppPlatformTokens.contentMaxWidth(viewportWidth);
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
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                physics: physics,
                padding: AppPlatformTokens.screenHorizontalPadding(
                  viewportWidth,
                ).add(const EdgeInsets.symmetric(vertical: AppSpacing.xl)),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: AppSectionCard(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            const AppIconBadge(
                              icon: Icons.medical_information_outlined,
                              size: 48,
                              iconSize: 26,
                              borderRadius: AppRadius.mdAll,
                              useGradient: true,
                            ),
                            const SizedBox(width: AppSpacing.sm + 2),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'MedNexo',
                                  style:
                                      theme.textTheme.headlineSmall?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                                Text(
                                  'Asistente clínico',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        Text(
                          'PWA en preparación',
                          style: theme.textTheme.headlineMedium,
                        ),
                        const SizedBox(height: AppSpacing.xs + 2),
                        Text(
                          'Esta build web valida que Flutter Web compila sin '
                          'arrastrar SQLCipher, ML Kit, sherpa_onnx ni dart:io. '
                          'La beta para iOS y la UI compartida llegan en las '
                          'siguientes issues de la Épica 7.',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.45,
                          ),
                        ),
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
                          'Plataforma: ${backend?.name ?? 'web'}. '
                          'Siguiente: #249 shell PWA, #251 cifrado ZK, '
                          '#253 API de blobs y #256 sesión web.',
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
