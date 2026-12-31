import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/web/web_shell.dart';

import '../helpers/tolerant_golden_comparator.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

Widget _buildShowcase(Brightness brightness) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.build(
      palette: MedNexoPalette.clinicalTeal,
      brightness: brightness,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSectionHeader(
              title: 'Componentes base',
              subtitle: 'Tokens v2 claro y oscuro',
              icon: Icons.palette_outlined,
            ),
            AppSectionCard(
              accentColor: brightness == Brightness.dark
                  ? MedNexoSemanticColors.dark.success
                  : MedNexoSemanticColors.light.success,
              onTap: () {},
              child: const Row(
                children: [
                  AppIconBadge(
                    icon: Icons.description_outlined,
                    useGradient: true,
                  ),
                  SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text('Nota clínica con acento lateral'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            const AppInlineBanner(
              title: 'Privacidad local-first',
              message: 'Datos cifrados únicamente en este dispositivo.',
              tone: AppBannerTone.info,
            ),
            const SizedBox(height: AppSpacing.sm),
            ThemeAppearancePicker(
              themeMode: brightness == Brightness.dark
                  ? ThemeMode.dark
                  : ThemeMode.light,
              palette: MedNexoPalette.clinicalTeal,
              onThemeModeChanged: (_) {},
              onPaletteChanged: (_) {},
            ),
            const SizedBox(height: AppSpacing.sm),
            const TextField(
              decoration: InputDecoration(
                labelText: 'Buscar',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                FilledButton(onPressed: () {}, child: const Text('Primario')),
                OutlinedButton(
                  onPressed: () {},
                  child: const Text('Secundario'),
                ),
                ChoiceChip(
                  label: const Text('Activo'),
                  selected: true,
                  onSelected: (_) {},
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  useTolerantGoldenComparator();
  group('Contraste WCAG AA (claro y oscuro)', () {
    for (final palette in MedNexoPalette.values) {
      for (final brightness in Brightness.values) {
        test('${palette.storageKey} (${brightness.name}) cumple WCAG AA', () {
          final theme = AppTheme.build(
            palette: palette,
            brightness: brightness,
          );
          final scheme = theme.colorScheme;
          final semantic = theme.extension<MedNexoSemanticColors>()!;

          final pairs = <String, (Color, Color)>{
            'primary/onPrimary': (scheme.primary, scheme.onPrimary),
            'primaryContainer/onPrimaryContainer': (
              scheme.primaryContainer,
              scheme.onPrimaryContainer,
            ),
            'secondary/onSecondary': (scheme.secondary, scheme.onSecondary),
            'secondaryContainer/onSecondaryContainer': (
              scheme.secondaryContainer,
              scheme.onSecondaryContainer,
            ),
            'error/onError': (scheme.error, scheme.onError),
            'errorContainer/onErrorContainer': (
              scheme.errorContainer,
              scheme.onErrorContainer,
            ),
            'surface/onSurface': (scheme.surface, scheme.onSurface),
            'surface/onSurfaceVariant': (
              scheme.surface,
              scheme.onSurfaceVariant,
            ),
            'canvas/onSurface': (
              theme.scaffoldBackgroundColor,
              scheme.onSurface,
            ),
            'success/onSuccess': (semantic.success, semantic.onSuccess),
            'successContainer/onSuccessContainer': (
              semantic.successContainer,
              semantic.onSuccessContainer,
            ),
            'warning/onWarning': (semantic.warning, semantic.onWarning),
            'warningContainer/onWarningContainer': (
              semantic.warningContainer,
              semantic.onWarningContainer,
            ),
            'info/onInfo': (semantic.info, semantic.onInfo),
            'infoContainer/onInfoContainer': (
              semantic.infoContainer,
              semantic.onInfoContainer,
            ),
          };

          for (final entry in pairs.entries) {
            final ratio = _contrastRatio(entry.value.$1, entry.value.$2);
            expect(
              ratio,
              greaterThanOrEqualTo(4.5),
              reason:
                  '${palette.storageKey} (${brightness.name}) ${entry.key} '
                  'tuvo contraste ${ratio.toStringAsFixed(2)}:1 (< 4.5:1)',
            );
          }
        });
      }
    }

    test('AppFieldPalette cumple contraste WCAG AA en claro y oscuro', () {
      for (var i = 0; i < AppFieldPalette.light.length; i++) {
        final lightRatio = _contrastRatio(
          AppFieldPalette.colorAt(i, brightness: Brightness.light),
          AppNeutralColors.lightSurface,
        );
        expect(
          lightRatio,
          greaterThanOrEqualTo(4.5),
          reason: 'AppFieldPalette.light[$i] contraste ${lightRatio.toStringAsFixed(2)}:1',
        );

        final darkRatio = _contrastRatio(
          AppFieldPalette.colorAt(i, brightness: Brightness.dark),
          AppNeutralColors.darkSurface,
        );
        expect(
          darkRatio,
          greaterThanOrEqualTo(4.5),
          reason: 'AppFieldPalette.dark[$i] contraste ${darkRatio.toStringAsFixed(2)}:1',
        );
      }
    });
  });

  group('Tokens v2 (elevación, movimiento y plataforma)', () {
    test('AppElevation aplica sombras suaves en claro y ninguna en oscuro', () {
      expect(AppElevation.card(Brightness.light), isNotEmpty);
      expect(AppElevation.card(Brightness.dark), isEmpty);
      expect(AppElevation.navBar(Brightness.light), isNotEmpty);
      expect(AppElevation.navBar(Brightness.dark), isEmpty);
      expect(
        AppElevation.accentGlow(
          MedNexoPalette.clinicalTeal.lightPrimary,
          Brightness.light,
        ),
        isNotEmpty,
      );
      expect(
        AppElevation.accentGlow(
          MedNexoPalette.clinicalTeal.darkPrimary,
          Brightness.dark,
        ),
        isEmpty,
      );
    });

    testWidgets('AppMotion.durationOf respeta disableAnimations', (tester) async {
      late Duration enabledDuration;
      late Duration disabledDuration;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              enabledDuration = AppMotion.durationOf(context, AppMotion.normal);
              return MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: Builder(
                  builder: (innerContext) {
                    disabledDuration = AppMotion.durationOf(
                      innerContext,
                      AppMotion.normal,
                    );
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(enabledDuration, AppMotion.normal);
      expect(disabledDuration, Duration.zero);
    });

    test('AppPlatformTokens adapta física, targets y ancho por plataforma', () {
      expect(
        AppPlatformTokens.scrollPhysics(TargetPlatform.iOS),
        isA<BouncingScrollPhysics>(),
      );
      expect(
        AppPlatformTokens.scrollPhysics(TargetPlatform.android),
        isA<ClampingScrollPhysics>(),
      );
      expect(AppPlatformTokens.minTouchTarget(TargetPlatform.iOS), 44);
      expect(AppPlatformTokens.minTouchTarget(TargetPlatform.android), 48);
      expect(
        AppPlatformTokens.contentMaxWidth(390),
        AppSpacing.contentMaxWidth,
      );
      expect(
        AppPlatformTokens.contentMaxWidth(1024),
        AppPlatformTokens.wideContentMaxWidth,
      );
    });
  });

  group('Showcase de componentes y paridad PWA claro/oscuro', () {
    for (final brightness in Brightness.values) {
      testWidgets('Showcase renderiza sin errores en ${brightness.name}',
          (tester) async {
        await tester.pumpWidget(_buildShowcase(brightness));
        await tester.pumpAndSettle();

        expect(find.text('Componentes base'), findsOneWidget);
        expect(find.text('Nota clínica con acento lateral'), findsOneWidget);
        expect(find.text('Privacidad local-first'), findsOneWidget);

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/design_system_${brightness.name}.png'),
        );
      });
    }

    testWidgets('MedNexoWebShell soporta tema claro y oscuro', (tester) async {
      await tester.pumpWidget(
        const MedNexoWebShell(themeMode: ThemeMode.dark),
      );
      await tester.pumpAndSettle();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.theme?.brightness, Brightness.light);
      expect(app.darkTheme?.brightness, Brightness.dark);
      expect(app.themeMode, ThemeMode.dark);
      expect(find.text('PWA en preparación'), findsOneWidget);
    });
  });
}
