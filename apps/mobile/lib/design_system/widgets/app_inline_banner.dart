import 'package:flutter/material.dart';

import '../tokens/app_colors.dart';
import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';

/// Tono semántico para mensajes y alertas en línea.
enum AppBannerTone { error, warning, success, info }

/// Banner compacto reutilizable para errores de formulario, avisos o estados.
class AppInlineBanner extends StatelessWidget {
  const AppInlineBanner({
    super.key,
    required this.message,
    this.tone = AppBannerTone.info,
    this.title,
    this.icon,
    this.action,
  });

  final String message;
  final AppBannerTone tone;
  final String? title;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);

    final (background, foreground, borderColor, defaultIcon) = switch (tone) {
      AppBannerTone.error => (
          scheme.errorContainer,
          scheme.onErrorContainer,
          scheme.error.withValues(alpha: 0.35),
          Icons.error_outline,
        ),
      AppBannerTone.warning => (
          semantic.warningContainer,
          semantic.onWarningContainer,
          semantic.warning.withValues(alpha: 0.35),
          Icons.warning_amber_outlined,
        ),
      AppBannerTone.success => (
          semantic.successContainer,
          semantic.onSuccessContainer,
          semantic.success.withValues(alpha: 0.35),
          Icons.check_circle_outline,
        ),
      AppBannerTone.info => (
          semantic.infoContainer,
          semantic.onInfoContainer,
          semantic.info.withValues(alpha: 0.3),
          Icons.info_outline,
        ),
    };

    return Semantics(
      liveRegion: tone == AppBannerTone.error,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm + 2,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          crossAxisAlignment: title != null
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: foreground.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon ?? defaultIcon, size: 18, color: foreground),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null) ...[
                    Text(
                      title!,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: foreground,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            if (action != null) ...[
              const SizedBox(width: AppSpacing.xs),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
