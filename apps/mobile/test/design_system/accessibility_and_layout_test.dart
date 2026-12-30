import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';

/// Matriz de filtro en escala de grises (simulación extrema de acromatopsia /
/// daltonismo total para comprobar que ningún estado depende solo del color).
const List<double> _grayscaleMatrix = <double>[
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
];

Widget _clinicalQaScene({
  required Brightness brightness,
  required double textScale,
  bool grayscale = false,
}) {
  Widget body = AppResponsiveLayout(
    child: ListView(
      children: [
        const SizedBox(height: AppSpacing.sm),
        AppPageHeader(
          title: 'Libreta clínica',
          subtitle: 'Clasificación estructurada de consulta',
          icon: Icons.menu_book_outlined,
          badge: const AppStatusChip(
            label: 'Borrador',
            icon: Icons.edit_note,
            tone: AppStatusTone.warning,
          ),
          primaryActionLabel: 'Guardar',
          onPrimaryAction: () {},
        ),
        const AppInlineBanner(
          message: 'Los campos incluyen forma y código además del color.',
          tone: AppBannerTone.info,
        ),
        const SizedBox(height: AppSpacing.sm),
        AppSectionCard(
          child: AppFieldLegend(
            fields: const [
              'Motivo de consulta',
              'Antecedentes',
              'Exploración física',
              'Diagnóstico',
              'Plan terapéutico',
            ],
            selectedIndex: 0,
            onSelect: (_) {},
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        AppSectionCard(
          padding: EdgeInsets.zero,
          child: AppSectionTile(
            title: 'Vista documento clínico',
            subtitle: 'Compatible con escala 200% y lectores de pantalla',
            icon: Icons.description_outlined,
            badge: const AppStatusChip(
              label: 'Verificado',
              icon: Icons.check_circle_outline,
              tone: AppStatusTone.success,
            ),
            onTap: () {},
          ),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    ),
  );

  if (grayscale) {
    body = ColorFiltered(
      colorFilter: const ColorFilter.matrix(_grayscaleMatrix),
      child: body,
    );
  }

  return MaterialApp(
    theme: AppTheme.build(
      palette: MedNexoPalette.clinicalTeal,
      brightness: brightness,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    ),
    home: Scaffold(body: body),
  );
}

void main() {
  group('Accesibilidad, 200% text scale y layouts adaptables (#159)', () {
    test('AppFieldAccessibilityCue asigna forma y código únicos por campo', () {
      final cues = List.generate(
        AppFieldAccessibilityCue.cues.length,
        AppFieldAccessibilityCue.forIndex,
      );
      expect(cues.map((c) => c.icon).toSet().length, cues.length);
      expect(cues.map((c) => c.code).toSet().length, cues.length);
      expect(cues.map((c) => c.shapeName).toSet().length, cues.length);
    });

    test('AppResponsiveLayout clasifica viewports correctamente', () {
      expect(
        AppResponsiveLayout.classifyWidth(320),
        AppViewportClass.compactPhone,
      );
      expect(AppResponsiveLayout.classifyWidth(390), AppViewportClass.phone);
      expect(AppResponsiveLayout.classifyWidth(800), AppViewportClass.tablet);
      expect(
        AppResponsiveLayout.classifyWidth(1280),
        AppViewportClass.desktopWide,
      );
    });

    final viewports = <String, Size>{
      'compact_phone_320x568': const Size(320, 568),
      'phone_390x844': const Size(390, 844),
      'landscape_844x390': const Size(844, 390),
      'tablet_1024x768': const Size(1024, 768),
    };

    for (final entry in viewports.entries) {
      testWidgets(
        'sin overflow al 200% en ${entry.key} (claro y oscuro + daltonismo)',
        (tester) async {
          tester.view.physicalSize = entry.value;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          for (final brightness in [Brightness.light, Brightness.dark]) {
            await tester.pumpWidget(
              _clinicalQaScene(
                brightness: brightness,
                textScale: 2.0,
                grayscale: brightness == Brightness.dark,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        },
      );
    }

    testWidgets(
      'tap targets >= 48dp y Semantics descriptivos para screen reader',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _clinicalQaScene(brightness: Brightness.light, textScale: 1.0),
          );
          await tester.pumpAndSettle();

          final firstTag = find.byType(AppAccessibleFieldTag).first;
          final size = tester.getSize(firstTag);
          expect(size.height, greaterThanOrEqualTo(48));
          expect(size.width, greaterThanOrEqualTo(48));

          final semantics = tester.getSemantics(firstTag);
          expect(semantics.label, contains('Motivo de consulta'));
          expect(semantics.label, contains('código A'));
          expect(semantics.label, contains('círculo'));

          final tile = find.byType(AppSectionTile);
          expect(tester.getSize(tile).height, greaterThanOrEqualTo(48));
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
