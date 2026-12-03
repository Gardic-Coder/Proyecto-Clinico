/// DDL canónico de la versión 1 de la base de datos clínica local cifrada
/// (ADR 0005, ADR 0006 y ADR 0009).
///
/// Todas las tablas —incluido el índice de búsqueda `notes_fts`— residen
/// dentro del único archivo SQLite cifrado con SQLCipher v4 (`sqlite3mc`).
class SchemaV1 {
  SchemaV1._();

  static const int version = 1;

  /// Sentencias DDL ordenadas por dependencias de claves foráneas.
  static const List<String> statements = [
    '''
    CREATE TABLE templates (
      id TEXT PRIMARY KEY NOT NULL,
      slug TEXT,
      origin TEXT NOT NULL CHECK (origin IN ('seed', 'user')),
      current_version INTEGER NOT NULL CHECK (current_version >= 1),
      archived_at TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE UNIQUE INDEX idx_templates_slug_unique
      ON templates(slug)
      WHERE slug IS NOT NULL
    ''',
    '''
    CREATE INDEX idx_templates_origin_archived
      ON templates(origin, archived_at)
    ''',
    '''
    CREATE TABLE template_versions (
      id TEXT PRIMARY KEY NOT NULL,
      template_id TEXT NOT NULL,
      version INTEGER NOT NULL CHECK (version >= 1),
      contract_version INTEGER NOT NULL DEFAULT 1 CHECK (contract_version >= 1),
      slug TEXT,
      language TEXT NOT NULL DEFAULT 'es',
      title TEXT NOT NULL,
      description TEXT,
      sections_json TEXT NOT NULL DEFAULT '[]',
      fields_json TEXT NOT NULL,
      created_at TEXT NOT NULL,
      UNIQUE (template_id, version),
      FOREIGN KEY (template_id) REFERENCES templates(id) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE INDEX idx_template_versions_template
      ON template_versions(template_id, version)
    ''',
    '''
    CREATE TABLE notes (
      id TEXT PRIMARY KEY NOT NULL,
      template_id TEXT NOT NULL,
      template_version INTEGER NOT NULL CHECK (template_version >= 1),
      contract_version INTEGER NOT NULL DEFAULT 1 CHECK (contract_version >= 1),
      title TEXT NOT NULL,
      status TEXT NOT NULL CHECK (status IN ('draft', 'finalized')),
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      FOREIGN KEY (template_id, template_version)
        REFERENCES template_versions(template_id, version)
        ON DELETE RESTRICT
    )
    ''',
    '''
    CREATE INDEX idx_notes_active_updated
      ON notes(deleted_at, updated_at DESC)
    ''',
    '''
    CREATE INDEX idx_notes_template_ref
      ON notes(template_id, template_version)
    ''',
    '''
    CREATE INDEX idx_notes_status_updated
      ON notes(status, updated_at DESC)
    ''',
    '''
    CREATE TABLE note_field_values (
      note_id TEXT NOT NULL,
      field_key TEXT NOT NULL,
      field_type TEXT NOT NULL CHECK (
        field_type IN (
          'text',
          'multiline',
          'number',
          'date',
          'datetime',
          'select',
          'boolean',
          'multiselect'
        )
      ),
      value_json TEXT,
      searchable_text TEXT NOT NULL DEFAULT '',
      source TEXT NOT NULL DEFAULT 'manual' CHECK (
        source IN ('manual', 'asr', 'ocr', 'pdf_import')
      ),
      PRIMARY KEY (note_id, field_key),
      FOREIGN KEY (note_id) REFERENCES notes(id) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE INDEX idx_note_field_values_note
      ON note_field_values(note_id)
    ''',
    '''
    CREATE VIRTUAL TABLE notes_fts USING fts5(
      note_id UNINDEXED,
      title,
      body,
      tokenize = 'unicode61 remove_diacritics 2'
    )
    ''',
    '''
    CREATE TABLE user_calculators (
      id TEXT PRIMARY KEY NOT NULL,
      contract_version INTEGER NOT NULL DEFAULT 1 CHECK (contract_version >= 1),
      version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
      title TEXT NOT NULL,
      category TEXT NOT NULL,
      definition_json TEXT NOT NULL,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE INDEX idx_user_calculators_category
      ON user_calculators(category, title)
    ''',
  ];
}
