import 'package:flutter/material.dart';

import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';
import 'app_icon_badge.dart';

/// Descriptor de una acción dentro de [showAppActionSheet].
class AppSheetAction<T> {
  const AppSheetAction({
    required this.value,
    required this.label,
    required this.icon,
    this.subtitle,
    this.destructive = false,
    this.enabled = true,
    this.key,
  });

  final T value;
  final String label;
  final IconData icon;
  final String? subtitle;
  final bool destructive;
  final bool enabled;
  final Key? key;
}

/// Hoja de acciones modal unificada para agrupar acciones secundarias de notas,
/// plantillas, calculadoras, libreta y documentos (#158).
Future<T?> showAppActionSheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<AppSheetAction<T>> actions,
}) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;

  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.xs,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              for (final action in actions)
                ListTile(
                  key: action.key,
                  enabled: action.enabled,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 2,
                  ),
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
                  leading: AppIconBadge(
                    icon: action.icon,
                    size: 36,
                    iconSize: 18,
                    backgroundColor: action.destructive
                        ? scheme.errorContainer
                        : null,
                    foregroundColor: action.destructive
                        ? scheme.onErrorContainer
                        : null,
                  ),
                  title: Text(
                    action.label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: action.destructive ? scheme.error : null,
                    ),
                  ),
                  subtitle: action.subtitle != null
                      ? Text(
                          action.subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : null,
                  onTap: action.enabled
                      ? () => Navigator.of(sheetContext).pop(action.value)
                      : null,
                ),
            ],
          ),
        ),
      );
    },
  );
}
