import 'package:flutter/material.dart';

import '../tokens/app_colors.dart';
import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';

/// Encabezado consistente para agrupar contenido dentro de una pantalla.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.trailing,
    this.padding = const EdgeInsets.only(bottom: AppSpacing.xs),
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: scheme.primaryContainer.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(
                icon,
                size: 14,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: AppSpacing.xs),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Superficie contenedora con borde sutil 1px, elevación suave en modo claro
/// y acento lateral opcional.
class AppSectionCard extends StatelessWidget {
  const AppSectionCard({
    super.key,
    required this.child,
    this.padding = AppSpacing.cardPadding,
    this.clipBehavior = Clip.antiAlias,
    this.backgroundColor,
    this.borderColor,
    this.accentColor,
    this.elevated = true,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Clip clipBehavior;
  final Color? backgroundColor;
  final Color? borderColor;
  final Color? accentColor;
  final bool elevated;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final semantic = MedNexoSemanticColors.of(context);

    final body = Padding(
      padding: padding,
      child: child,
    );

    final interactive = onTap != null
        ? InkWell(
            borderRadius: AppRadius.mdAll,
            onTap: onTap,
            child: body,
          )
        : body;

    final cardContent = accentColor == null
        ? interactive
        : Stack(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 3.5),
                child: interactive,
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 3.5,
                child: ColoredBox(color: accentColor!),
              ),
            ],
          );

    final card = Material(
      color: backgroundColor ?? theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.mdAll,
        side: BorderSide(color: borderColor ?? semantic.borderSubtle),
      ),
      clipBehavior: clipBehavior,
      child: cardContent,
    );

    if (!elevated || isDark) {
      return card;
    }

    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: AppRadius.mdAll,
        boxShadow: [
          BoxShadow(
            color: Color(0x0D0F172A),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: card,
    );
  }
}
