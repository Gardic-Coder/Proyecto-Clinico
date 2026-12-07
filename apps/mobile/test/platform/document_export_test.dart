import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/features/import/docx_text_extractor.dart';
import 'package:mednexo/platform/export/client_pdf_builder.dart';
import 'package:mednexo/platform/export/docx_exporter.dart';
import 'package:mednexo/platform/export/pdf_exporter.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:xml/xml.dart';

void main() {
  group('DocxExporter (#218)', () {
    test('genera un .docx OOXML válido con secciones, tabla y viñetas en orden', () {
      final bytes = DocxExporter.buildDocxBytes(
        title: 'Evolución clínica <Urgencias> & Control',
        subtitle: 'SOAP  ·  Paciente: Ana Pérez  ·  Fecha: 2026-12-07',
        sections: const [
          DocumentSectionEntry(
            sectionTitle: 'Subjetivo',
            label: 'Motivo de consulta',
            body: 'Cefalea frontal pulsátil desde hace 48h.',
            style: SectionStyle.narrative,
          ),
          DocumentSectionEntry(
            sectionTitle: 'Objetivo',
            label: 'Signos vitales',
            body: 'TA 128/82 mmHg · FC 74 lpm · Temp 36.7 °C',
            style: SectionStyle.table,
          ),
          DocumentSectionEntry(
            sectionTitle: 'Plan',
            label: 'Indicaciones',
            body: 'Paracetamol 500 mg c/8h\nHidratación oral\nControl en 48h',
            style: SectionStyle.bullets,
          ),
        ],
      );

      // Cabecera ZIP (PK\x03\x04)
      expect(bytes.length, greaterThan(500));
      expect(bytes[0], 0x50);
      expect(bytes[1], 0x4B);

      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      final names = archive.files.map((f) => f.name).toSet();
      expect(
        names,
        containsAll([
          '[Content_Types].xml',
          '_rels/.rels',
          'word/_rels/document.xml.rels',
          'word/styles.xml',
          'word/document.xml',
        ]),
      );

      final docEntry =
          archive.files.firstWhere((f) => f.name == 'word/document.xml');
      final docXml = utf8.decode(docEntry.content as List<int>);
      final parsed = XmlDocument.parse(docXml);
      expect(parsed.rootElement.name.local, 'document');

      // Debe incluir tabla OOXML para SectionStyle.table.
      final tables = parsed.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == 'tbl');
      expect(tables.length, 1);

      // Round-trip con DocxTextExtractor respetando orden de secciones.
      final extracted = const DocxTextExtractor().extract(bytes);
      expect(extracted.text, contains('Evolución clínica <Urgencias> & Control'));
      expect(extracted.text, contains('SUBJETIVO'));
      expect(extracted.text, contains('Cefalea frontal pulsátil'));
      expect(extracted.text, contains('Signos vitales'));
      expect(extracted.text, contains('TA 128/82 mmHg'));
      expect(extracted.text, contains('•  Paracetamol 500 mg c/8h'));

      final idxSubjetivo = extracted.text.indexOf('SUBJETIVO');
      final idxObjetivo = extracted.text.indexOf('OBJETIVO');
      final idxPlan = extracted.text.indexOf('PLAN');
      expect(idxSubjetivo, lessThan(idxObjetivo));
      expect(idxObjetivo, lessThan(idxPlan));
    });
  });

  group('ClientPdfBuilder (#218)', () {
    test('genera un PDF 1.4 válido y soporta paginación multipágina', () {
      final manySections = List<DocumentSectionEntry>.generate(
        24,
        (i) => DocumentSectionEntry(
          sectionTitle: i == 0 ? 'Anamnesis' : null,
          label: 'Sección ${i + 1}',
          body: 'Texto clínico de evaluación número ${i + 1} con detalles '
              'de evolución, signos vitales y tratamiento indicado para el paciente.',
          style: i.isEven ? SectionStyle.narrative : SectionStyle.table,
        ),
      );

      final bytes = ClientPdfBuilder.buildPdfBytes(
        title: 'Nota de Evolución Clínica',
        subtitle: 'SOAP  ·  Fecha: 2026-12-07',
        sections: manySections,
      );

      final ascii = latin1.decode(Uint8List.fromList(bytes));
      expect(ascii, startsWith('%PDF-1.4'));
      expect(ascii.trimRight(), endsWith('%%EOF'));
      // Debe generar más de una página para 24 secciones.
      expect(ascii, contains('/Count 2'));
      expect(ascii, contains('Nota de Evoluci'));
      expect(ascii, contains('MedNexo'));
    });
  });
}
