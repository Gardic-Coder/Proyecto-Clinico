import 'package:flutter/material.dart';

import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';
import 'app_icon_badge.dart';

/// Cabecera estándar de página para mantener jerarquía visual consistente entre
/// Notas, Plantillas, Calculadoras, Libreta y Contexto de paciente (#158).
///
/// Garantiza como máximo una acción primaria explícita por encabezado.
class AppPageHeader extends StatelessWidget {
  const AppPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.badge,
    this.primaryActionLabel,
    this.primaryActionIcon,
    this.onPrimaryAction,
    this.secondaryTrailing,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? badge;
  final String? primaryActionLabel;
  final IconData? primaryActionIcon;
  final VoidCallback? onPrimaryAction;
  final Widget? secondaryTrailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            AppIconBadge(
              icon: icon!,
              size: 38,
              iconSize: 20,
              borderRadius: AppRadius.smAll,
              useGradient: true,
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleLarge,
                    ),
                    ?badge,
                  ],
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (secondaryTrailing != null) ...[
            const SizedBox(width: AppSpacing.xs),
            secondaryTrailing!,
          ],
          if (primaryActionLabel != null && onPrimaryAction != null) ...[
            const SizedBox(width: AppSpacing.xs),
            primaryActionIcon != null
                ? FilledButton.icon(
                    onPressed: onPrimaryAction,
                    icon: Icon(primaryActionIcon, size: 18),
                    label: Text(primaryActionLabel!),
                  )
                : FilledButton(
                    onPressed: onPrimaryAction,
                    child: Text(primaryActionLabel!),
                  ),
          ],
        ],
      ),
    );
  }
}
