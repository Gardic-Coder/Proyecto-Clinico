import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';

void main() {
  group('Componentes compartidos de consistencia UX (#158)', () {
    testWidgets('AppPageHeader muestra título, badge y acción primaria única', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: AppPageHeader(
                title: 'Plantillas clínicas',
                subtitle: 'Galería estructurada',
                icon: Icons.view_list_rounded,
                badge: const AppStatusChip(
                  label: 'Borrador',
                  icon: Icons.edit_note,
                  tone: AppStatusTone.warning,
                ),
                primaryActionLabel: 'Usar plantilla',
                primaryActionIcon: Icons.add,
                onPrimaryAction: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Plantillas clínicas'), findsOneWidget);
      expect(find.text('Borrador'), findsOneWidget);
      await tester.tap(find.text('Usar plantilla'));
      expect(tapped, isTrue);
    });

    testWidgets('showAppActionSheet agrupa acciones y devuelve la selección', (
      tester,
    ) async {
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selected = await showAppActionSheet<String>(
                    context,
                    title: 'Acciones de nota',
                    subtitle: 'Selecciona una operación',
                    actions: const [
                      AppSheetAction(
                        value: 'export',
                        label: 'Exportar PDF',
                        icon: Icons.picture_as_pdf_outlined,
                      ),
                      AppSheetAction(
                        value: 'delete',
                        label: 'Eliminar nota',
                        icon: Icons.delete_outline,
                        destructive: true,
                      ),
                    ],
                  );
                },
                child: const Text('Abrir menú'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir menú'));
      await tester.pumpAndSettle();
      expect(find.text('Acciones de nota'), findsOneWidget);
      await tester.tap(find.text('Exportar PDF'));
      await tester.pumpAndSettle();
      expect(selected, 'export');
    });

    testWidgets('showAppConfirmDialog confirma o cancela correctamente', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showAppConfirmDialog(
                    context,
                    title: 'Archivar plantilla',
                    message: 'Las notas previas permanecerán intactas.',
                    confirmLabel: 'Archivar',
                    destructive: true,
                    icon: Icons.archive_outlined,
                  );
                },
                child: const Text('Pedir confirmación'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Pedir confirmación'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app_confirm_dialog')), findsOneWidget);
      await tester.tap(find.text('Archivar'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('AppFilterChipBar y AppSectionTile mantienen interacción uniforme',
        (tester) async {
      var active = 'all';
      var tileTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Column(
                children: [
                  AppFilterChipBar<String>(
                    selected: active,
                    onSelected: (v) => setState(() => active = v),
                    options: const [
                      AppFilterOption(value: 'all', label: 'Todas', count: 5),
                      AppFilterOption(
                        value: 'fav',
                        label: 'Favoritas',
                        icon: Icons.star_outline,
                        count: 2,
                      ),
                    ],
                  ),
                  AppSectionCard(
                    padding: EdgeInsets.zero,
                    child: AppSectionTile(
                      title: 'Escala de Glasgow',
                      subtitle: 'Neurología · Evaluación rápida',
                      icon: Icons.calculate_outlined,
                      badge: const AppStatusChip(
                        label: 'Favorita',
                        icon: Icons.star,
                        tone: AppStatusTone.info,
                      ),
                      onTap: () => tileTapped = true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Favoritas (2)'));
      await tester.pump();
      expect(active, 'fav');

      await tester.tap(find.text('Escala de Glasgow'));
      expect(tileTapped, isTrue);
    });
  });
}
