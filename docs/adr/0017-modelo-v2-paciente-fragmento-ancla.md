# ADR 0017 — Modelo local v2: Paciente, Encuentro, Fragmento, Ancla y Embedding

- **Estado:** Aceptado
- **Fecha:** 2026-12-05
- **Issue:** [#198](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/198)
- **Supersede:** [ADR 0006](0006-modelo-plantilla-nota-campo.md) §2.1 (la ausencia de entidad `Paciente`).
- **Amendado por:** [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) §2.4 — `Patient` se sincroniza como blob cifrado; deja de ser “nunca sincronizado”. §2.13 — la nube retiene blobs cifrados y tombstones, no texto plano.
- **Relacionado:** [ADR 0005](0005-local-first-cifrado.md), [ADR 0009](0009-eleccion-bd-local-cifrada.md), [ADR 0010](0010-ocr-on-device-y-mapeo-heuristico.md), [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md), [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md), [ADR 0020](0020-rag-clinico-licencias-dlc.md).
- **Desbloquea:** #201, #203, #204, #205, #208, #239, #240, #242.

---

## 1. Contexto

El [ADR 0006](0006-modelo-plantilla-nota-campo.md) fijó un modelo local `Plantilla / Nota / Campo` sin entidad `Paciente`. Esa decisión fue correcta para el MVP inicial, pero el nuevo alcance del módulo de Notas, Plantillas e IA exige:

1. **Cruce directo de PII** contra los datos del paciente activo antes de enviar texto a IA de servidor.
2. **Antecedentes y evoluciones previas** del mismo paciente para búsqueda semántica local.
3. **Libreta inteligente** con fragmentos de texto clasificados por campo y resaltados por color.
4. **Plantillas creadas desde fotos** con anclas espaciales (`boundingBox`) y semánticas (texto de ejemplo / vector).
5. **Mapeo semántico local** con vectores de anclas y aprendizaje adaptativo por médico.
6. **Vista documento** desacoplada del JSON estructurado.

Sin un modelo de paciente y sin fragmentos, el filtro PII no puede cruzar nombres/documentos reales, y el mapeo semántico no puede buscar en la historia previa del paciente. Por eso se introduce el modelo v2.

---

## 2. Decisión

### 2.1 Entidades

```text
Patient (paciente local)
  └── 1..N Encounter (episodio/asistencia)
  └── 1..N Note (nota clínica)
             ├── 1..N NoteFieldValue (valor canónico por campo)
             └── 1..N NoteFragment (procedencia y estado de libreta)

Template
  └── 1..N TemplateVersion
             ├── 0..N SectionDefinition
             ├── 1..N FieldDefinition
             └── 0..N TemplateAnchor (ancla espacial + semántica)

Embedding (índice regenerable)
  ├── chunk
  ├── template_anchor
  ├── user_anchor
  ├── note_fragment
  └── cie10

UserAnchor (aprendizaje adaptativo por médico)
```

`TemplateAnchor` y `Embedding` son entidades **lógicas**. En v2, las anclas se guardan dentro del JSON de `TemplateVersion` y los vectores en la tabla `embeddings`; no se crea una tabla `template_anchors` salvo que una consulta concreta lo exija.

### 2.2 `Patient`

Entidad local cifrada en reposo con SQLCipher. En modo local-first no sale del dispositivo; si el usuario activa la nube Zero-Knowledge opcional, solo viaja como blob cifrado en cliente ([ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) §2.4).

| Columna | Tipo | Nulable | Descripción |
|---|---|---|---|
| `id` | `TEXT` PK | No | UUIDv7 local. |
| `display_name` | `TEXT` | No | Nombre visible para el médico. |
| `first_names` | `TEXT` | Sí | Nombres. |
| `last_names` | `TEXT` | Sí | Apellidos. |
| `document_type` | `TEXT` | Sí | `cedula`, `passport`, `other`. |
| `document_number` | `TEXT` | Sí | Documento/cédula. |
| `birth_date` | `TEXT` | Sí | ISO-8601 (`YYYY-MM-DD`). |
| `sex` | `TEXT` | Sí | `female`, `male`, `other`, `unknown`. |
| `phone` | `TEXT` | Sí | Teléfono. |
| `email` | `TEXT` | Sí | Correo. |
| `address` | `TEXT` | Sí | Dirección. |
| `notes` | `TEXT` | Sí | Nota libre local. |
| `is_placeholder` | `INTEGER` | No | `1` para el paciente sintético de migración. |
| `created_at` | `TEXT` | No | ISO-8601 UTC. |
| `updated_at` | `TEXT` | No | ISO-8601 UTC. |
| `deleted_at` | `TEXT` | Sí | Soft-delete. |

Índices:

- `idx_patients_document` sobre `document_number`.
- `idx_patients_name` sobre `lower(display_name)`.
- `idx_patients_deleted` sobre `deleted_at`.

### 2.3 `Encounter`

| Columna | Tipo | Nulable | Descripción |
|---|---|---|---|
| `id` | `TEXT` PK | No | UUIDv7. |
| `patient_id` | `TEXT` | No | FK a `patients.id`. |
| `occurred_at` | `TEXT` | No | Fecha/hora del episodio. |
| `type` | `TEXT` | No | `outpatient`, `emergency`, `inpatient`, `other`. |
| `reason` | `TEXT` | Sí | Motivo. |
| `specialty` | `TEXT` | Sí | Especialidad. |
| `location` | `TEXT` | Sí | Centro/servicio. |
| `created_at` | `TEXT` | No | ISO-8601 UTC. |
| `updated_at` | `TEXT` | No | ISO-8601 UTC. |
| `deleted_at` | `TEXT` | Sí | Soft-delete. |

`Encounter.patient_id` es `ON DELETE CASCADE`; las notas impiden borrar un paciente con notas sin un proceso explícito de purga.

### 2.4 `Note`

Se mantienen las columnas del ADR 0006 y se añaden:

| Columna | Tipo | Nulable | Descripción |
|---|---|---|---|
| `patient_id` | `TEXT` | **No** | FK a `patients.id`. |
| `encounter_id` | `TEXT` | Sí | FK a `encounters.id`. |

Reglas:

- **Toda nota pertenece a un paciente.** No hay notas huérfanas.
- `encounter_id` es opcional: una nota puede existir sin episodio, pero si existe debe pertenecer al mismo paciente.
- `patient_id` es `ON DELETE RESTRICT`: borrar un paciente exige borrar o reasignar sus notas.
- `encounter_id` es `ON DELETE SET NULL`.

### 2.5 `NoteFragment`

Unidad de la libreta. No sustituye a `NoteFieldValue`; guarda la procedencia y el estado de edición.

| Columna | Tipo | Nulable | Descripción |
|---|---|---|---|
| `id` | `TEXT` PK | No | UUIDv7. |
| `note_id` | `TEXT` | No | FK a `notes.id`, `ON DELETE CASCADE`. |
| `text` | `TEXT` | No | Texto del fragmento. |
| `start_offset` | `INTEGER` | Sí | Offset en el texto original. |
| `end_offset` | `INTEGER` | Sí | Offset final. |
| `source` | `TEXT` | No | `manual`, `asr`, `ocr`, `pdf_import`, `docx_import`. |
| `confidence` | `REAL` | Sí | 0..1. |
| `field_key` | `TEXT` | Sí | Campo asignado; `NULL` si no está asignado. |
| `bbox_json` | `TEXT` | Sí | `{x,y,w,h}` normalizado 0..1. |
| `page` | `INTEGER` | Sí | Página del documento/foto. |
| `order_index` | `INTEGER` | No | Orden en la libreta. |
| `created_at` | `TEXT` | No | ISO-8601 UTC. |
| `updated_at` | `TEXT` | No | ISO-8601 UTC. |

Índices:

- `idx_note_fragments_note` sobre `note_id, order_index`.
- `idx_note_fragments_field` sobre `note_id, field_key`.

### 2.6 Fuente de verdad: `NoteFieldValue` vs `NoteFragment`

**Decisión:** `NoteFieldValue` es el valor canónico de la nota. `NoteFragment` es la procedencia y el estado de edición de la libreta.

Reglas de sincronización:

1. Al asignar un fragmento a un campo, el valor del campo se actualiza con el texto del fragmento (tras validación de tipo).
2. Al editar manualmente un campo, se crea o actualiza un fragmento con `source = manual` para conservar la trazabilidad.
3. Si un campo tiene varios fragmentos, el valor canónico es el que el médico confirme; los fragmentos quedan como procedencia.
4. Borrar un valor de campo no borra los fragmentos; los fragmentos quedan sin asignar.
5. Al finalizar la nota, los valores se congelan; los fragmentos se conservan para auditoría local.
6. La vista documento se genera desde `NoteFieldValue`, no desde los fragmentos.

### 2.7 `TemplateVersion` v2

Se añade al contrato:

| Campo | Tipo | Descripción |
|---|---|---|
| `contract_version` | `2` | Nueva versión del contrato. |
| `anchors` | `TemplateAnchor[]` | Anclas espaciales/semánticas. |
| `layout` | `object` | Tamaño de página, orientación, márgenes, orden y colores. |
| `source_image_ref` | `string?` | Referencia local a la imagen de origen. |
| `source_text` | `string?` | Texto de ejemplo de la plantilla. |

Ejemplo de `layout`:

```json
{
  "page": { "size": "A4", "orientation": "portrait", "margins_mm": 15 },
  "field_colors": {
    "motivo_consulta": "azul",
    "ta_sistolica": "verde",
    "diagnostico": "violeta"
  },
  "section_order": ["s", "o", "a", "p"]
}
```

Los colores se guardan como **tokens semánticos** (`azul`, `verde`, etc.), no como hexadecimales, para que el tema claro/oscuro y la accesibilidad los resuelvan.

### 2.8 `TemplateAnchor`

```json
{
  "id": "anchor_001",
  "field_key": "ta_sistolica",
  "section_key": "o",
  "bbox": { "x": 0.12, "y": 0.34, "w": 0.20, "h": 0.04 },
  "page": 1,
  "example_text": "TA: 145/90 mmHg",
  "vector_ref": "embedding:template_anchor:anchor_001",
  "order": 2
}
```

Reglas:

- `bbox` normalizado `0..1` respecto a la imagen/página.
- `field_key` o `section_key`; exactamente uno.
- `example_text` se usa para generar el ancla semántica.
- `vector_ref` apunta a `embeddings` y es opcional hasta que el DLC esté instalado.
- Se guardan en `template_versions.anchors_json` para mantener la versión inmutable y portable.

### 2.9 `Embedding`

Tabla de índice, regenerable, no es fuente de verdad clínica.

| Columna | Tipo | Nulable | Descripción |
|---|---|---|---|
| `id` | `TEXT` PK | No | UUIDv7. |
| `owner_type` | `TEXT` | No | `chunk`, `template_anchor`, `user_anchor`, `note_fragment`, `cie10`. |
| `owner_id` | `TEXT` | No | ID del propietario lógico. |
| `model_id` | `TEXT` | No | Modelo de embeddings. |
| `model_version` | `TEXT` | No | Revisión/versión. |
| `dims` | `INTEGER` | No | Dimensiones. |
| `quant` | `TEXT` | No | `float32`, `float16`, `int8`. |
| `vector` | `BLOB` | No | Vector serializado. |
| `created_at` | `TEXT` | No | ISO-8601 UTC. |

Restricción única: `(owner_type, owner_id, model_id, model_version)`.

**Decisión de almacenamiento:** BLOB en SQLite + búsqueda brute-force en `Isolate` para el MVP del DLC. La evaluación de `sqlite-vec` se hará en #235/#237; si se adopta, la tabla lógica se mantiene y cambia el índice físico.

### 2.10 `UserAnchor`

Aprendizaje adaptativo por médico. **Sí se incluye en backups**, porque no es regenerable.

| Columna | Tipo | Nulable | Descripción |
|---|---|---|---|
| `id` | `TEXT` PK | No | UUIDv7. |
| `doctor_id` | `TEXT` | No | `user_id` de cuenta o perfil local. |
| `field_key` | `TEXT` | No | Campo al que se asocia. |
| `text` | `TEXT` | No | Frase corregida. |
| `vector` | `BLOB` | No | Vector. |
| `model_id` | `TEXT` | No | Modelo. |
| `model_version` | `TEXT` | No | Versión. |
| `dims` | `INTEGER` | No | Dimensiones. |
| `quant` | `TEXT` | No | Cuantización. |
| `use_count` | `INTEGER` | No | Usos. |
| `last_used_at` | `TEXT` | Sí | Último uso. |
| `created_at` | `TEXT` | No | ISO-8601 UTC. |
| `updated_at` | `TEXT` | No | ISO-8601 UTC. |

### 2.11 Versionado

Tres ejes independientes, como en el ADR 0006:

1. **`db_schema_version`**: evoluciona de `2` a `3` (`patients`, `encounters`, `notes.patient_id`, columnas v2 en `template_versions`, `patients_fts`) y `4` (`note_fragments`, `note_autosave_draft.fragments_json`), dejando `embeddings` y `user_anchors` para `v5` cuando aterrice la capa semántica/RAG (ver [`docs/database-migrations.md`](../database-migrations.md)).
2. **`contract_version`**: pasa de `1` a `2` para plantillas y notas.
3. **`template_version`**: sigue siendo Copy-on-Write por plantilla.

Compatibilidad:

- Plantilla v1: se lee; al editarla se crea una v2 con `anchors = []` y `layout` por defecto.
- Plantilla v2: se lee/escribe con anclas y layout.
- Nota v1/v2: se migra a v3. Si no tiene paciente, se le asigna un paciente placeholder (`is_placeholder = 1`).
- Borrador de autoguardado v2: se migra con `patient_id`; si no tiene, se le asigna el placeholder.

### 2.12 Migración `v2 -> v3`

Pasos:

1. **Backup** cifrado previo y verificación de integridad.
2. Crear `patients`, `encounters`, `note_fragments`, `embeddings`, `user_anchors`.
3. Añadir a `template_versions`: `anchors_json`, `layout_json`, `source_image_ref`, `source_text`.
4. Reconstruir `notes` con `patient_id NOT NULL` y `encounter_id`:
   - Crear `notes_v3`.
   - Copiar datos.
   - Si hay notas sin paciente, crear un `Patient` placeholder y asignarlo.
   - Borrar `notes` y renombrar `notes_v3`.
5. Reconstruir `note_autosave_draft` con `patient_id NOT NULL` y `encounter_id`.
6. Crear índices y `patients_fts`.
7. Backfill de `patients_fts`.
8. Ejecutar `PRAGMA foreign_key_check` y `PRAGMA integrity_check`.
9. Commit atómico.

Si cualquier paso falla, la BD original queda intacta.

### 2.13 Borrado y retención

- **Soft-delete:** `deleted_at` oculta la entidad de la UI.
- **Purga de paciente:** confirmación explícita; borra notas, fragmentos, valores, embeddings de esos fragmentos, encuentros y paciente en una transacción.
- **Crypto-shredding:** al borrar todos los datos, se destruye la DEK y se eliminan los archivos `.db`, `-wal`, `-shm`.
- **Backups:** incluyen pacientes, encuentros, notas, fragmentos, plantillas y `user_anchors`; excluyen `embeddings` regenerables.
- **Retención:** el usuario controla. En Android/iOS sin sync no hay retención remota. Con sync/PWA hay **blobs cifrados** y tombstones en nube con retención limitada ([ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) §2.4/§2.13); nunca hay texto plano remoto.

### 2.14 Búsqueda

- `notes_fts` se mantiene para notas.
- `patients_fts` se añade para nombre y documento.
- `note_fragments` puede indexarse en FTS si la búsqueda por fragmento lo requiere; se decide en #157/#208.
- Toda indexación vive dentro de la BD cifrada.

### 2.15 Clasificación PII

| Entidad | Campos PII | Uso |
|---|---|---|
| `Patient` | nombre, apellidos, documento, teléfono, email, dirección, fecha de nacimiento | Filtro PII local y visualización. |
| `Note` | `title` puede contener PII | Filtro PII local; nunca se envía. |
| `NoteFieldValue` | `pii = true` en la definición del campo | Filtro PII local. |
| `NoteFragment` | Hereda del campo/nota | Filtro PII local. |
| `TemplateVersion` | Etiquetas/descripciones no deben contener PII | Se validan al guardar. |

---

## 3. Diagrama ER

```mermaid
erDiagram
    PATIENT ||--o{ ENCOUNTER : has
    PATIENT ||--o{ NOTE : has
    ENCOUNTER ||--o{ NOTE : groups
    NOTE ||--o{ NOTE_FIELD_VALUE : has
    NOTE ||--o{ NOTE_FRAGMENT : contains
    TEMPLATE ||--o{ TEMPLATE_VERSION : versions
    TEMPLATE_VERSION ||--o{ NOTE : instantiates
    TEMPLATE_VERSION ||--o{ TEMPLATE_ANCHOR : defines
    NOTE_FRAGMENT ||--o{ EMBEDDING : vectorizes
    TEMPLATE_ANCHOR ||--o{ EMBEDDING : vectorizes
    USER_ANCHOR ||--o{ EMBEDDING : vectorizes

    PATIENT {
      text id PK
      text display_name
      text document_number
      text birth_date
      int is_placeholder
    }
    ENCOUNTER {
      text id PK
      text patient_id FK
      text occurred_at
      text type
    }
    NOTE {
      text id PK
      text patient_id FK
      text encounter_id FK
      text template_id
      int template_version
      text status
    }
    NOTE_FRAGMENT {
      text id PK
      text note_id FK
      text text
      text source
      text field_key
      text bbox_json
      int page
    }
    TEMPLATE_VERSION {
      text id PK
      text template_id FK
      int version
      int contract_version
      text anchors_json
      text layout_json
    }
    TEMPLATE_ANCHOR {
      text id PK
      text field_key
      text section_key
      text bbox
      text example_text
    }
    EMBEDDING {
      text id PK
      text owner_type
      text owner_id
      text model_id
      int dims
      blob vector
    }
    USER_ANCHOR {
      text id PK
      text doctor_id
      text field_key
      text text
      blob vector
    }
```

---

## 4. Matriz de compatibilidad

| Origen | Destino v3 | Acción |
|---|---|---|
| Nota v1 sin paciente | v3 | Asignar paciente placeholder; se puede reasignar. |
| Nota v2 con paciente | v3 | Migración directa. |
| Borrador v2 sin paciente | v3 | Asignar paciente placeholder. |
| Plantilla v1 | v3 | Leer; al editar, crear v2. |
| Plantilla v2 | v3 | Leer/escribir con anclas. |
| Backup v2 | v3 | Restaurar y migrar. |
| Backup v3 | v3 | Restaurar directo. |

---

## 5. Revisión de privacidad

- [ ] Los campos PII de `Patient` están cifrados en reposo por SQLCipher.
- [ ] Ningún campo PII se escribe en logs, telemetría ni archivos temporales.
- [ ] El filtro PII usa `Patient` solo en local; el mapping nunca sale del dispositivo.
- [ ] Los backups `.mnx` incluyen PII y están cifrados con Argon2id + AES-256-GCM.
- [ ] El borrado de paciente elimina notas, fragmentos y vectores asociados.
- [ ] Las plantillas no deben contener PII en etiquetas/descripciones; se valida al guardar.
- [ ] La búsqueda FTS no crea índices en texto plano fuera de la BD cifrada.

---

## 6. Alternativas consideradas

1. **Mantener el modelo sin `Paciente`:** rechazado; impide el cruce PII y los antecedentes.
2. **`patient_id` nullable:** rechazado por decisión de producto; no hay notas en producción y se quiere integridad desde el inicio.
3. **Tabla `template_anchors` separada:** rechazada para v2; el JSON de `TemplateVersion` preserva inmutabilidad y portabilidad. Se puede añadir un índice derivado si una consulta lo exige.
4. **Vectores en `sqlite-vec` desde v3:** aplazado; BLOB + brute-force es suficiente para el MVP del DLC y se evaluará en #235/#237.
5. **Fragmentos como fuente de verdad:** rechazado; `NoteFieldValue` sigue siendo el valor canónico y los fragmentos son procedencia.

---

## 7. Consecuencias

**Positivas:**

- El filtro PII puede cruzar datos reales del paciente.
- La libreta y el documento comparten un modelo claro.
- Las plantillas visuales conservan anclas espaciales y semánticas.
- El aprendizaje adaptativo tiene un lugar definido (`user_anchors`).
- La migración preserva notas existentes con un placeholder seguro.

**Negativas / trade-offs:**

- La BD crece con pacientes, fragmentos y vectores.
- La migración v2 → v3 es delicada y exige tests de fixtures.
- Hay que definir deduplicación/fusión de pacientes en una versión futura.
- Los vectores regenerables deben excluirse de backups para no inflarlos.

---

## 8. Preguntas abiertas

1. ¿Se soportará fusión/deduplicación de pacientes en v3 o se pospone?
2. ¿Se almacenará dirección/teléfono/email siempre o solo si el usuario los introduce?
3. ¿Se adoptará `sqlite-vec` en el DLC o se mantendrá brute-force?
4. ¿Cómo se gestionan múltiples perfiles de médico en un mismo dispositivo?
5. ¿Se indexarán fragmentos en FTS o solo notas y pacientes?

---

## 9. Referencias

- [ADR 0005](0005-local-first-cifrado.md) — cifrado local y Keystore.
- [ADR 0006](0006-modelo-plantilla-nota-campo.md) — modelo anterior; §2.1 supersedida.
- [ADR 0009](0009-eleccion-bd-local-cifrada.md) — Drift + SQLite3MultipleCiphers.
- [ADR 0010](0010-ocr-on-device-y-mapeo-heuristico.md) — OCR y mapeo heurístico.
- [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) — IA de servidor y PII.
- [ADR 0020](0020-rag-clinico-licencias-dlc.md) — RAG y DLC.
- Issues: #201, #203, #204, #205, #208, #239, #240, #242.
