/// DDL incremental de la versión 4 de la base clínica local cifrada.
///
/// Introduce:
/// - `note_fragments`: texto libre, procedencia, confianza, campo, bbox, página,
///   orden, revisión y tombstone.
/// - `fragments_json` en `note_autosave_draft`.
/// - Backfill de un fragmento por cada `note_field_value` existente.
class SchemaV4 {
  SchemaV4._();

  static const int version = 4;

  static const List<String> statements = [
    '''
    CREATE TABLE note_fragments (
      id TEXT PRIMARY KEY NOT NULL,
      note_id TEXT NOT NULL,
      text TEXT NOT NULL CHECK (length(text) > 0),
      start_offset INTEGER,
      end_offset INTEGER,
      source TEXT NOT NULL CHECK (
        source IN ('manual', 'asr', 'ocr', 'pdf_import', 'docx_import')
      ),
      confidence REAL CHECK (
        confidence IS NULL OR (confidence >= 0 AND confidence <= 1)
      ),
      field_key TEXT,
      bbox_json TEXT,
      page INTEGER CHECK (page IS NULL OR page >= 1),
      order_index INTEGER NOT NULL CHECK (order_index >= 0),
      revision INTEGER NOT NULL DEFAULT 0 CHECK (revision >= 0),
      deleted_at TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      FOREIGN KEY (note_id) REFERENCES notes(id) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE INDEX idx_note_fragments_note_order
      ON note_fragments(note_id, order_index)
    ''',
    '''
    CREATE INDEX idx_note_fragments_note_field
      ON note_fragments(note_id, field_key)
    ''',
    '''
    CREATE INDEX idx_note_fragments_deleted
      ON note_fragments(note_id, deleted_at)
    ''',
    '''
    ALTER TABLE note_autosave_draft
      ADD COLUMN fragments_json TEXT
    ''',
    '''
    INSERT INTO note_fragments (
      id, note_id, text, source, field_key, order_index, confidence,
      created_at, updated_at
    )
    SELECT 'frag_' || v.note_id || '_' || v.field_key,
           v.note_id,
           coalesce(nullif(v.searchable_text, ''), v.field_key),
           v.source,
           v.field_key,
           row_number() over (partition by v.note_id order by v.field_key) - 1,
           1.0,
           n.updated_at,
           n.updated_at
    FROM note_field_values v
    INNER JOIN notes n ON n.id = v.note_id
    ''',
  ];
}
