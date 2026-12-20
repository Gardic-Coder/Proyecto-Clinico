import '../../templates/models/field_type.dart';

/// Sección ordenada lista para renderizar o exportar en PDF/DOCX según el estilo de la plantilla.
class DocumentSectionEntry {
  const DocumentSectionEntry({
    required this.label,
    required this.body,
    this.sectionTitle,
    this.style = SectionStyle.narrative,
  });

  final String label;
  final String body;
  final String? sectionTitle;
  final SectionStyle style;
}
