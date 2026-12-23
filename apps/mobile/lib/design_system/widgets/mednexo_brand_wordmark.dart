import 'package:flutter/material.dart';

import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';

/// Logotipo + wordmark de MedNexo reutilizable en login, estados vacíos y
/// pantalla/diálogo "Acerca de".
///
/// Usa exclusivamente assets locales empaquetados (`assets/branding/mednexo_logo.png`),
/// sin dependencias de red.
class MedNexoBrandWordmark extends StatelessWidget {
  const MedNexoBrandWordmark({
    super.key,
    this.markSize = 40,
    this.showSubtitle = false,
    this.subtitle = 'Asistente clínico local-first',
    this.centered = false,
  });

  final double markSize;
  final bool showSubtitle;
  final String subtitle;
  final bool centered;

  static const String logoAssetPath = 'assets/branding/mednexo_logo.png';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final mark = ClipRRect(
      borderRadius: BorderRadius.circular(markSize * 0.24),
      child: Image.asset(
        logoAssetPath,
        width: markSize,
        height: markSize,
        fit: BoxFit.cover,
        semanticLabel: 'Logotipo de MedNexo',
        errorBuilder: (_, _, _) => Container(
          width: markSize,
          height: markSize,
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(markSize * 0.24),
          ),
          child: Icon(
            Icons.local_hospital_rounded,
            size: markSize * 0.56,
            color: scheme.onPrimary,
          ),
        ),
      ),
    );

    final wordmark = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: 'Med',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
              letterSpacing: -0.3,
            ),
          ),
          TextSpan(
            text: 'Nexo',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: scheme.primary,
              letterSpacing: -0.3,
            ),
          ),
        ],
      ),
    );

    final textColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        wordmark,
        if (showSubtitle) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    if (centered) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          mark,
          const SizedBox(height: AppSpacing.xs),
          textColumn,
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(width: AppSpacing.sm),
        Flexible(child: textColumn),
      ],
    );
  }
}

/// Diálogo estándar "Acerca de MedNexo" con identidad visual, versión y
/// garantías de privacidad clínica.
Future<void> showMedNexoAboutDialog(
  BuildContext context, {
  String version = '0.2.5',
}) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        key: const ValueKey('mednexo_about_dialog'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MedNexoBrandWordmark(
              markSize: 56,
              showSubtitle: true,
              centered: true,
            ),
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xxs,
              ),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: AppRadius.pillAll,
              ),
              child: Text(
                'Versión $version',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Documentación clínica estructurada, offline-first y con cifrado '
              'local o de extremo a extremo. No sustituye el criterio médico.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              showLicensePage(
                context: context,
                applicationName: 'MedNexo',
                applicationVersion: version,
              );
            },
            child: const Text('Licencias'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      );
    },
  );
}
