/// DDL incremental de la versión 3 de la base clínica local cifrada.
///
/// Introduce:
/// - `patients` y `encounters` (ADR 0017).
/// - `patient_id NOT NULL` y `encounter_id` en `notes`.
/// - `patient_id`/`encounter_id` en `note_autosave_draft`.
/// - Columnas v2 de plantilla: `anchors_json`, `layout_json`,
///   `source_image_ref`, `source_text`.
/// - `patients_fts` para búsqueda local de pacientes.
///
/// La migración reconstruye `notes` y `note_autosave_draft` porque SQLite no
/// permite añadir una columna `NOT NULL` sin valor por defecto. El runner de
/// migraciones desactiva temporalmente las claves foráneas y las verifica al
/// terminar.
class SchemaV3 {
  SchemaV3._();

  static const int version = 3;

  /// Paciente sintético para notas/drafts legacy sin paciente.
  static const String placeholderPatientId =
      '01950f3a-0000-7000-8000-0000000000ff';

  static const String _placeholderName = 'Paciente sin identificar';
  static const String _placeholderTs = '2026-12-05T00:00:00.000Z';

  static const List<String> statements = [
    '''
    CREATE TABLE patients (
      id TEXT PRIMARY KEY NOT NULL,
      display_name TEXT NOT NULL CHECK (length(display_name) > 0),
      first_names TEXT,
      last_names TEXT,
      document_type TEXT CHECK (
        document_type IS NULL OR document_type IN ('cedula', 'passport', 'other')
      ),
      document_number TEXT,
      birth_date TEXT,
      sex TEXT CHECK (
        sex IS NULL OR sex IN ('female', 'male', 'other', 'unknown')
      ),
      phone TEXT,
      email TEXT,
      address TEXT,
      notes TEXT,
      is_placeholder INTEGER NOT NULL DEFAULT 0 CHECK (is_placeholder IN (0, 1)),
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT
    )
    ''',
    '''
    CREATE INDEX idx_patients_document
      ON patients(document_number)
      WHERE document_number IS NOT NULL
    ''',
    '''
    CREATE INDEX idx_patients_name
      ON patients(lower(display_name))
    ''',
    '''
    CREATE INDEX idx_patients_deleted
      ON patients(deleted_at)
    ''',
    '''
    CREATE TABLE encounters (
      id TEXT PRIMARY KEY NOT NULL,
      patient_id TEXT NOT NULL,
      occurred_at TEXT NOT NULL,
      type TEXT NOT NULL CHECK (
        type IN ('outpatient', 'emergency', 'inpatient', 'other')
      ),
      reason TEXT,
      specialty TEXT,
      location TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      FOREIGN KEY (patient_id) REFERENCES patients(id) ON DELETE CASCADE
    )
    ''',
    '''
    CREATE INDEX idx_encounters_patient_occurred
      ON encounters(patient_id, occurred_at DESC)
    ''',
    '''
    CREATE VIRTUAL TABLE patients_fts USING fts5(
      patient_id UNINDEXED,
      display_name,
      document_number,
      tokenize = 'unicode61 remove_diacritics 2'
    )
    ''',
    '''
    ALTER TABLE template_versions
      ADD COLUMN anchors_json TEXT NOT NULL DEFAULT '[]'
    ''',
    '''
    ALTER TABLE template_versions
      ADD COLUMN layout_json TEXT NOT NULL DEFAULT '{}'
    ''',
    '''
    ALTER TABLE template_versions
      ADD COLUMN source_image_ref TEXT
    ''',
    '''
    ALTER TABLE template_versions
      ADD COLUMN source_text TEXT
    ''',
    '''
    ALTER TABLE templates
      ADD COLUMN revision INTEGER NOT NULL DEFAULT 0
    ''',
    '''
    ALTER TABLE templates
      ADD COLUMN deleted_at TEXT
    ''',
    '''
    INSERT OR IGNORE INTO patients (
      id, display_name, is_placeholder, created_at, updated_at
    )
    VALUES (
      '$placeholderPatientId', '$_placeholderName', 1,
      '$_placeholderTs', '$_placeholderTs'
    )
    ''',
    '''
    CREATE TABLE notes_v3 (
      id TEXT PRIMARY KEY NOT NULL,
      patient_id TEXT NOT NULL CHECK (length(patient_id) > 0),
      encounter_id TEXT,
      template_id TEXT NOT NULL,
      template_version INTEGER NOT NULL CHECK (template_version >= 1),
      contract_version INTEGER NOT NULL DEFAULT 2 CHECK (contract_version >= 1),
      title TEXT NOT NULL,
      status TEXT NOT NULL CHECK (status IN ('draft', 'finalized')),
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      FOREIGN KEY (patient_id) REFERENCES patients(id) ON DELETE RESTRICT,
      FOREIGN KEY (encounter_id) REFERENCES encounters(id) ON DELETE SET NULL,
      FOREIGN KEY (template_id, template_version)
        REFERENCES template_versions(template_id, version)
        ON DELETE RESTRICT
    )
    ''',
    '''
    INSERT INTO notes_v3 (
      id, patient_id, encounter_id, template_id, template_version,
      contract_version, title, status, created_at, updated_at, deleted_at
    )
    SELECT id, '$placeholderPatientId', NULL, template_id, template_version,
           2, title, status, created_at, updated_at, deleted_at
    FROM notes
    ''',
    '''
    DROP TABLE notes
    ''',
    '''
    ALTER TABLE notes_v3 RENAME TO notes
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
    CREATE INDEX idx_notes_patient_updated
      ON notes(patient_id, updated_at DESC)
    ''',
    '''
    CREATE INDEX idx_notes_encounter
      ON notes(encounter_id)
    ''',
    '''
    CREATE TABLE note_autosave_draft_v3 (
      id INTEGER PRIMARY KEY NOT NULL CHECK (id = 1),
      source_note_id TEXT,
      patient_id TEXT NOT NULL CHECK (length(patient_id) > 0),
      encounter_id TEXT,
      template_id TEXT NOT NULL,
      template_version INTEGER NOT NULL CHECK (template_version >= 1),
      contract_version INTEGER NOT NULL DEFAULT 2 CHECK (contract_version >= 1),
      title TEXT NOT NULL DEFAULT '',
      status TEXT NOT NULL CHECK (status IN ('draft', 'finalized')),
      values_json TEXT NOT NULL DEFAULT '[]',
      updated_at TEXT NOT NULL,
      FOREIGN KEY (source_note_id) REFERENCES notes(id) ON DELETE SET NULL,
      FOREIGN KEY (patient_id) REFERENCES patients(id) ON DELETE RESTRICT,
      FOREIGN KEY (encounter_id) REFERENCES encounters(id) ON DELETE SET NULL,
      FOREIGN KEY (template_id, template_version)
        REFERENCES template_versions(template_id, version)
        ON DELETE RESTRICT
    )
    ''',
    '''
    INSERT INTO note_autosave_draft_v3 (
      id, source_note_id, patient_id, encounter_id, template_id,
      template_version, contract_version, title, status, values_json, updated_at
    )
    SELECT id, source_note_id, '$placeholderPatientId', NULL, template_id,
           template_version, 2, title, status, values_json, updated_at
    FROM note_autosave_draft
    ''',
    '''
    DROP TABLE note_autosave_draft
    ''',
    '''
    ALTER TABLE note_autosave_draft_v3 RENAME TO note_autosave_draft
    ''',
    '''
    INSERT INTO patients_fts (patient_id, display_name, document_number)
    SELECT id, display_name, coalesce(document_number, '')
    FROM patients
    ''',
  ];
}
