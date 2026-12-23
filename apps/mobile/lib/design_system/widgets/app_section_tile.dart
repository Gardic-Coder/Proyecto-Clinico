import 'package:flutter/material.dart';

import '../tokens/app_spacing.dart';
import 'app_icon_badge.dart';

/// Fila estándar reutilizable dentro de [AppSectionCard] para los flujos de
/// Notas, Plantillas, Calculadoras, Libreta y Ajustes (#158).
///
/// Garantiza altura táctil mínima accesible (≥ 48 dp), icono semántico y
/// jerarquía tipográfica uniforme.
class AppSectionTile extends StatelessWidget {
  const AppSectionTile({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.badge,
    this.trailing,
    this.onTap,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? badge;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: ListTile(
        leading: icon != null
            ? AppIconBadge(
                icon: icon!,
                size: 36,
                iconSize: 18,
                backgroundColor: destructive ? scheme.errorContainer : null,
                foregroundColor: destructive ? scheme.onErrorContainer : null,
              )
            : null,
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: destructive ? scheme.error : null,
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: AppSpacing.xs),
              badge!,
            ],
          ],
        ),
        subtitle: subtitle != null
            ? Text(
                subtitle!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            : null,
        trailing: trailing ??
            (onTap != null ? const Icon(Icons.chevron_right) : null),
        onTap: onTap,
      ),
    );
  }
}
