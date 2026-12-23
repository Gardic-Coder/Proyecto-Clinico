import 'package:flutter/material.dart';

import '../tokens/app_colors.dart';
import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';

enum AppStatusTone { neutral, info, success, warning, danger }

/// Chip semántico con icono + texto (no depende únicamente del color para
/// comunicar estado: compatible con accesibilidad y daltonismo, #158/#159).
class AppStatusChip extends StatelessWidget {
  const AppStatusChip({
    super.key,
    required this.label,
    this.icon,
    this.tone = AppStatusTone.neutral,
  });

  final String label;
  final IconData? icon;
  final AppStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);

    final (bg, fg) = switch (tone) {
      AppStatusTone.neutral => (
          scheme.surfaceContainerHigh,
          scheme.onSurfaceVariant,
        ),
      AppStatusTone.info => (
          semantic.infoContainer,
          semantic.onInfoContainer,
        ),
      AppStatusTone.success => (
          semantic.successContainer,
          semantic.onSuccessContainer,
        ),
      AppStatusTone.warning => (
          semantic.warningContainer,
          semantic.onWarningContainer,
        ),
      AppStatusTone.danger => (
          scheme.errorContainer,
          scheme.onErrorContainer,
        ),
    };

    return Semantics(
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs + 2,
          vertical: 3,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: AppRadius.pillAll,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opción individual para [AppFilterChipBar].
class AppFilterOption<T> {
  const AppFilterOption({
    required this.value,
    required this.label,
    this.icon,
    this.count,
  });

  final T value;
  final String label;
  final IconData? icon;
  final int? count;
}

/// Barra horizontal uniforme de filtros como chips compartida entre Notas,
/// Plantillas y Calculadoras (#158).
class AppFilterChipBar<T> extends StatelessWidget {
  const AppFilterChipBar({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.padding = const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
  });

  final List<AppFilterOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(width: AppSpacing.xs),
            ChoiceChip(
              avatar: options[i].icon != null
                  ? Icon(options[i].icon, size: 16)
                  : null,
              label: Text(
                options[i].count != null
                    ? '${options[i].label} (${options[i].count})'
                    : options[i].label,
              ),
              selected: options[i].value == selected,
              onSelected: (_) => onSelected(options[i].value),
            ),
          ],
        ],
      ),
    );
  }
}
