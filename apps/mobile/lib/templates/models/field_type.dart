/// Versión anterior del contrato, todavía aceptada para lectura/migración.
const int kTemplateContractVersionV1 = 1;

/// Versión actual del contrato JSON de plantillas y campos (ADR 0017).
///
/// Las notas usan su propia constante `kNoteContractVersion` para no acoplar
/// ambos ciclos de vida.
const int kTemplateContractVersion = 2;

/// Tipos de campo del Contrato `v1` de MedNexo.
///
/// Incluye los 7 tipos base del ADR 0006 más `datetime` para cubrir sin pérdida
/// todos los tipos del extractor schema-aware en `mednexo-ml` (#60/#67).
enum FieldType {
  text('text'),
  multiline('multiline'),
  number('number'),
  date('date'),
  datetime('datetime'),
  select('select'),
  boolean('boolean'),
  multiselect('multiselect');

  const FieldType(this.wireName);

  final String wireName;

  /// Cardinalidad natural del campo (`many` para `multiselect`, `one` el resto).
  FieldCardinality get defaultCardinality => this == FieldType.multiselect
      ? FieldCardinality.many
      : FieldCardinality.one;

  static FieldType? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final t in values) {
      if (t.wireName == normalized) return t;
    }
    return null;
  }
}

/// Subtipo semántico opcional para refinar campos `text` (ej. cédula o nº HC).
enum FieldSubtype {
  identifier('identifier');

  const FieldSubtype(this.wireName);

  final String wireName;

  static FieldSubtype? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final s in values) {
      if (s.wireName == normalized) return s;
    }
    return null;
  }
}

/// Cardinalidad de extracción/almacenamiento de un campo.
enum FieldCardinality {
  one('one'),
  many('many');

  const FieldCardinality(this.wireName);

  final String wireName;
}

/// Estilo de presentación / renderizado de una sección (compatible con `mednexo-ml`).
enum SectionStyle {
  narrative('narrative'),
  table('table'),
  bullets('bullets');

  const SectionStyle(this.wireName);

  final String wireName;

  static SectionStyle? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final s in values) {
      if (s.wireName == normalized) return s;
    }
    return null;
  }
}
