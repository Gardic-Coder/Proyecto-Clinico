import 'package:flutter/material.dart';

import '../tokens/app_colors.dart';
import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';

/// Señal visual accesible (icono geométrico + código textual) que acompaña al
/// color de campo en la libreta y el editor de recuadros (#159).
///
/// Garantiza que la clasificación clínica se entienda sin depender únicamente
/// del color (compatible con daltonismo y lectores de pantalla).
class AppFieldAccessibilityCue {
  const AppFieldAccessibilityCue({
    required this.icon,
    required this.code,
    required this.shapeName,
  });

  final IconData icon;
  final String code;
  final String shapeName;

  static const List<AppFieldAccessibilityCue> cues = [
    AppFieldAccessibilityCue(
      icon: Icons.circle,
      code: 'A',
      shapeName: 'círculo',
    ),
    AppFieldAccessibilityCue(
      icon: Icons.change_history,
      code: 'B',
      shapeName: 'triángulo',
    ),
    AppFieldAccessibilityCue(
      icon: Icons.square,
      code: 'C',
      shapeName: 'cuadrado',
    ),
    AppFieldAccessibilityCue(
      icon: Icons.star,
      code: 'D',
      shapeName: 'estrella',
    ),
    AppFieldAccessibilityCue(
      icon: Icons.diamond,
      code: 'E',
      shapeName: 'rombo',
    ),
    AppFieldAccessibilityCue(
      icon: Icons.hexagon,
      code: 'F',
      shapeName: 'hexágono',
    ),
    AppFieldAccessibilityCue(
      icon: Icons.bookmark,
      code: 'G',
      shapeName: 'marcador',
    ),
    AppFieldAccessibilityCue(
      icon: Icons.flag,
      code: 'H',
      shapeName: 'bandera',
    ),
  ];

  static AppFieldAccessibilityCue forIndex(int index) {
    final safe = index.abs() % cues.length;
    return cues[safe];
  }
}

/// Etiqueta de campo clínico accesible: combina color de [AppFieldPalette],
/// forma geométrica, código corto y etiqueta textual con área táctil ≥ 48 dp.
class AppAccessibleFieldTag extends StatelessWidget {
  const AppAccessibleFieldTag({
    super.key,
    required this.colorIndex,
    required this.label,
    this.selected = false,
    this.onTap,
  });

  final int colorIndex;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cue = AppFieldAccessibilityCue.forIndex(colorIndex);
    final fg = AppFieldPalette.colorAt(
      colorIndex,
      brightness: theme.brightness,
    );
    final bg = fg.withValues(alpha: theme.brightness == Brightness.dark ? 0.16 : 0.10);

    final chip = Semantics(
      button: onTap != null,
      selected: selected,
      label: 'Campo $label, código ${cue.code}, marcador ${cue.shapeName}',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.smAll,
            side: BorderSide(
              color: selected ? fg : fg.withValues(alpha: 0.35),
              width: selected ? 2 : 1,
            ),
          ),
          child: InkWell(
            borderRadius: AppRadius.smAll,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(cue.icon, size: 15, color: fg),
                  const SizedBox(width: 4),
                  Text(
                    '${cue.code} · ',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      label,
                      softWrap: true,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return chip;
  }
}

/// Leyenda accesible de campos de libreta/recuadros para que la clasificación
/// sea comprensible en escala de grises o con lector de pantalla (#159).
class AppFieldLegend extends StatelessWidget {
  const AppFieldLegend({
    super.key,
    required this.fields,
    this.selectedIndex,
    this.onSelect,
  });

  final List<String> fields;
  final int? selectedIndex;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: 'Leyenda de campos clínicos',
      child: Wrap(
        spacing: AppSpacing.xs,
        runSpacing: AppSpacing.xs,
        children: [
          for (var i = 0; i < fields.length; i++)
            AppAccessibleFieldTag(
              colorIndex: i,
              label: fields[i],
              selected: selectedIndex == i,
              onTap: onSelect != null ? () => onSelect!(i) : null,
            ),
        ],
      ),
    );
  }
}
