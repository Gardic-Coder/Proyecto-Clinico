import 'package:flutter/material.dart';

import '../tokens/app_colors.dart';
import '../tokens/app_spacing.dart';

/// Selector personalizable de modo (Sistema / Claro / Oscuro) y color de acento.
///
/// Las paletas se presentan únicamente mediante muestras circulares de color,
/// manteniendo sus nombres internos solo para código y accesibilidad.
class ThemeAppearancePicker extends StatelessWidget {
  const ThemeAppearancePicker({
    super.key,
    required this.themeMode,
    required this.palette,
    required this.onThemeModeChanged,
    required this.onPaletteChanged,
  });

  final ThemeMode themeMode;
  final MedNexoPalette palette;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ValueChanged<MedNexoPalette> onPaletteChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveBrightness = switch (themeMode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => theme.brightness,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Tema',
          style: theme.textTheme.labelMedium,
        ),
        const SizedBox(height: AppSpacing.xxs),
        SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment<ThemeMode>(
              value: ThemeMode.system,
              icon: Icon(Icons.brightness_auto_outlined, size: 17),
              label: Text('Sistema'),
            ),
            ButtonSegment<ThemeMode>(
              value: ThemeMode.light,
              icon: Icon(Icons.light_mode_outlined, size: 17),
              label: Text('Claro'),
            ),
            ButtonSegment<ThemeMode>(
              value: ThemeMode.dark,
              icon: Icon(Icons.dark_mode_outlined, size: 17),
              label: Text('Oscuro'),
            ),
          ],
          selected: {themeMode},
          onSelectionChanged: (selection) {
            if (selection.isNotEmpty) {
              onThemeModeChanged(selection.first);
            }
          },
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Color',
          style: theme.textTheme.labelMedium,
        ),
        const SizedBox(height: AppSpacing.xxs),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final candidate in MedNexoPalette.values)
              _PaletteSwatch(
                palette: candidate,
                brightness: effectiveBrightness,
                selected: candidate == palette,
                onTap: () => onPaletteChanged(candidate),
              ),
          ],
        ),
      ],
    );
  }
}

class _PaletteSwatch extends StatelessWidget {
  const _PaletteSwatch({
    required this.palette,
    required this.brightness,
    required this.selected,
    required this.onTap,
  });

  final MedNexoPalette palette;
  final Brightness brightness;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = palette.swatchColor(brightness);
    final checkColor = palette.onSwatchColor(brightness);
    final semantic = MedNexoSemanticColors.of(context);

    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      button: true,
      selected: selected,
      label: palette.internalName,
      child: InkWell(
        key: ValueKey<String>('palette_swatch_${palette.storageKey}'),
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: AnimatedScale(
          scale: selected ? 1.08 : 1.0,
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            width: 42,
            height: 42,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? color : semantic.borderSubtle,
                width: selected ? 2.2 : 1,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
              child: selected
                  ? Icon(
                      Icons.check,
                      size: 18,
                      color: checkColor,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
