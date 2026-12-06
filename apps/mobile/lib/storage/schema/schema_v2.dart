/// DDL incremental de la versión 2 de la base de datos clínica local cifrada
/// (Issue #20 — Parte 1: copia temporal única de autoguardado).
///
/// La tabla `note_autosave_draft` impone un único slot activo (`id = 1`) dentro
/// del archivo SQLCipher v4, garantizando que:
/// - Toda edición (nota nueva, borrador o nota finalizada) se autoguarda cifrada
///   en esta copia temporal sin sobrescribir la nota original.
/// - Al pulsar **Guardar**, se reemplaza/crea la nota en `notes` y se borra el
///   slot temporal en una misma transacción atómica.
/// - Al cancelar/descartar, basta con eliminar el registro `id = 1`.
class SchemaV2 {
  SchemaV2._();

  static const int version = 2;

  static const List<String> statements = [
    '''
    CREATE TABLE note_autosave_draft (
      id INTEGER PRIMARY KEY NOT NULL CHECK (id = 1),
      source_note_id TEXT,
      template_id TEXT NOT NULL,
      template_version INTEGER NOT NULL CHECK (template_version >= 1),
      contract_version INTEGER NOT NULL DEFAULT 1 CHECK (contract_version >= 1),
      title TEXT NOT NULL DEFAULT '',
      status TEXT NOT NULL CHECK (status IN ('draft', 'finalized')),
      values_json TEXT NOT NULL DEFAULT '[]',
      updated_at TEXT NOT NULL,
      FOREIGN KEY (template_id, template_version)
        REFERENCES template_versions(template_id, version)
        ON DELETE RESTRICT,
      FOREIGN KEY (source_note_id)
        REFERENCES notes(id)
        ON DELETE SET NULL
    )
    ''',
  ];
}
