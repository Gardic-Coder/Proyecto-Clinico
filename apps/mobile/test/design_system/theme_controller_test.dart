import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ThemeController', () {
    test('inicia con valores por defecto seguros (sistema + teal clínico)', () {
      final controller = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      addTearDown(controller.dispose);

      expect(controller.themeMode, ThemeMode.system);
      expect(controller.palette, MedNexoPalette.clinicalTeal);
      expect(controller.isLoaded, isFalse);
    });

    test('persiste y recarga modo y paleta en el almacén', () async {
      final store = InMemoryThemePreferencesStore();
      final first = ThemeController(store: store);
      addTearDown(first.dispose);

      await first.setThemeMode(ThemeMode.dark);
      await first.setPalette(MedNexoPalette.surgicalEmerald);

      final second = ThemeController(store: store);
      addTearDown(second.dispose);
      await second.load();

      expect(second.isLoaded, isTrue);
      expect(second.themeMode, ThemeMode.dark);
      expect(second.palette, MedNexoPalette.surgicalEmerald);
    });

    test('persiste correctamente en SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final first = ThemeController();
      addTearDown(first.dispose);

      await first.setThemeMode(ThemeMode.light);
      await first.setPalette(MedNexoPalette.cardioBurgundy);

      final second = ThemeController();
      addTearDown(second.dispose);
      await second.load();

      expect(second.themeMode, ThemeMode.light);
      expect(second.palette, MedNexoPalette.cardioBurgundy);
    });

    test('valores desconocidos en disco caen al defecto sin lanzar errores',
        () async {
      final store = InMemoryThemePreferencesStore(
        initialValues: {
          ThemeController.themeModeKey: 'sepia_invalido',
          ThemeController.paletteKey: 'neon_purple',
        },
      );
      final controller = ThemeController(store: store);
      addTearDown(controller.dispose);

      await controller.load();

      expect(controller.isLoaded, isTrue);
      expect(controller.themeMode, ThemeMode.system);
      expect(controller.palette, MedNexoPalette.clinicalTeal);
    });

    test('reset restaura valores por defecto y actualiza persistencia',
        () async {
      final store = InMemoryThemePreferencesStore();
      final controller = ThemeController(store: store);
      addTearDown(controller.dispose);

      await controller.setThemeMode(ThemeMode.dark);
      await controller.setPalette(MedNexoPalette.hospitalBlue);
      await controller.reset();

      expect(controller.themeMode, ThemeMode.system);
      expect(controller.palette, MedNexoPalette.clinicalTeal);
      expect(await store.read(ThemeController.themeModeKey), 'system');
      expect(await store.read(ThemeController.paletteKey), 'clinical_teal');
    });
  });

  group('AppTheme', () {
    test('construye temas claro y oscuro válidos para todas las paletas', () {
      final lightPrimaries = <Color>{};
      final darkPrimaries = <Color>{};

      for (final palette in MedNexoPalette.values) {
        final light = AppTheme.build(
          palette: palette,
          brightness: Brightness.light,
        );
        final dark = AppTheme.build(
          palette: palette,
          brightness: Brightness.dark,
        );

        expect(light.brightness, Brightness.light);
        expect(dark.brightness, Brightness.dark);
        expect(light.colorScheme.primary, palette.lightPrimary);
        expect(dark.colorScheme.primary, palette.darkPrimary);
        expect(light.extension<MedNexoSemanticColors>(), isNotNull);
        expect(dark.extension<MedNexoSemanticColors>(), isNotNull);

        lightPrimaries.add(light.colorScheme.primary);
        darkPrimaries.add(dark.colorScheme.primary);
      }

      expect(lightPrimaries.length, MedNexoPalette.values.length);
      expect(darkPrimaries.length, MedNexoPalette.values.length);
    });
  });
}
