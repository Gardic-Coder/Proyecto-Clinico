import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/notebook/notepad_document_preview_screen.dart';
import 'package:mednexo/platform/export/pdf_exporter.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';

import '../../helpers/tolerant_golden_comparator.dart';

void main() {
  useTolerantGoldenComparator();
  const sampleSections = [
    DocumentSectionEntry(
      sectionTitle: 'Anamnesis',
      label: 'Motivo de consulta',
      body: 'Control de hipertensión arterial y cefalea matutina leve.',
      style: SectionStyle.narrative,
    ),
    DocumentSectionEntry(
      sectionTitle: 'Exploración física',
      label: 'Signos vitales',
      body: 'TA 130/80 mmHg · FC 72 lpm · SatO2 98%',
      style: SectionStyle.table,
    ),
    DocumentSectionEntry(
      sectionTitle: 'Plan terapéutico',
      label: 'Indicaciones',
      body: 'Continuar enalapril 10 mg c/12h\nControl de PA en domicilio\nCita en 15 días',
      style: SectionStyle.bullets,
    ),
  ];

  Widget buildSubject({
    Future<String?> Function()? onExportPdf,
    Future<String?> Function()? onExportDocx,
    Future<void> Function(NoteStatus)? onSaveNote,
  }) {
    return MaterialApp(
      theme: AppTheme.build(
        palette: MedNexoPalette.clinicalTeal,
        brightness: Brightness.light,
      ),
      home: NotepadDocumentPreviewScreen(
        title: 'Control de Hipertensión',
        templateTitle: 'Nota SOAP',
        patientName: 'Ana Pérez',
        sections: sampleSections,
        dateOverride: DateTime(2026, 12, 7),
        onSaveNote: onSaveNote ?? (_) async {},
        onExportPdf: onExportPdf,
        onExportDocx: onExportDocx,
      ),
    );
  }

  group('NotepadDocumentPreviewScreen (#218)', () {
    testWidgets('renderiza secciones en orden y dispara export PDF y DOCX',
        (tester) async {
      var pdfCalls = 0;
      var docxCalls = 0;

      await tester.pumpWidget(
        buildSubject(
          onExportPdf: () async {
            pdfCalls++;
            return '/tmp/out.pdf';
          },
          onExportDocx: () async {
            docxCalls++;
            return '/tmp/out.docx';
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ANAMNESIS'), findsOneWidget);
      expect(find.text('EXPLORACIÓN FÍSICA'), findsOneWidget);
      expect(find.text('PLAN TERAPÉUTICO'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('doc_preview_export_pdf_button')));
      await tester.pumpAndSettle();
      expect(pdfCalls, 1);
      expect(find.textContaining('PDF generado'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('doc_preview_export_docx_button')));
      await tester.pumpAndSettle();
      expect(docxCalls, 1);
      expect(find.textContaining('DOCX generado'), findsOneWidget);
    });

    testWidgets('golden de layout de vista documento', (tester) async {
      tester.view.physicalSize = const Size(430, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(NotepadDocumentPreviewScreen),
        matchesGoldenFile('goldens/notepad_document_preview.png'),
      );
    });
  });
}
