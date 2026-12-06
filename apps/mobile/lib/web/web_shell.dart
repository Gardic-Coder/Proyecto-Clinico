import 'package:flutter/material.dart';

import '../platform/platform_backend.dart';
import '../platform/platform_capabilities.dart';

/// Shell mínimo de la PWA.
///
/// Esta pantalla existe para validar el target web y la selección condicional
/// de bootstrap (#248a). La UI compartida de la PWA se conecta en #249/#250.
class MedNexoWebShell extends StatelessWidget {
  const MedNexoWebShell({super.key, this.backend});

  final PlatformBackend? backend;

  static const _capabilities = PlatformCapabilities.web;

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF0F766E),
        brightness: Brightness.light,
      ),
      useMaterial3: true,
    );

    return MaterialApp(
      title: 'MedNexo — PWA',
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Card(
                  elevation: 0,
                  color: theme.colorScheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                    side: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.medical_information_outlined,
                              size: 36,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 12),
                            Text(
                              'MedNexo',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'PWA en preparación',
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Esta build web valida que Flutter Web compila sin '
                          'arrastrar SQLCipher, ML Kit, sherpa_onnx ni dart:io. '
                          'La beta para iOS y la UI compartida llegan en las '
                          'siguientes issues de la Épica 7.',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: const [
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
                        const SizedBox(height: 24),
                        _CapabilityRow(
                          label: 'IA local',
                          value: _capabilities.localAi,
                        ),
                        _CapabilityRow(
                          label: 'IA de servidor',
                          value: _capabilities.serverAi,
                        ),
                        _CapabilityRow(
                          label: 'BD local cifrada',
                          value: _capabilities.localDb,
                        ),
                        _CapabilityRow(
                          label: 'Sync cifrada',
                          value: _capabilities.cloudSync,
                        ),
                        _CapabilityRow(
                          label: 'DLC Offline Plus',
                          value: _capabilities.dlc,
                        ),
                        _CapabilityRow(
                          label: 'Grabación en background',
                          value: _capabilities.backgroundRecording,
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Plataforma: ${backend?.name ?? 'web'}. '
                          'Siguiente: #249 shell PWA, #251 cifrado ZK, '
                          '#253 API de blobs y #256 sesión web.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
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
