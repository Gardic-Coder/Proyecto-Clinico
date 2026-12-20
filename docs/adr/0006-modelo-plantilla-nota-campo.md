# ADR 0006 — Modelo Lógico Local (`Plantilla / Nota / Campo`) y Versionado

> **Actualización 2026-12-05:** el [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md) supersede §2.1 e introduce `Patient`, `Encounter`, `NoteFragment`, `TemplateAnchor` y `Embedding`. El resto del modelo y el versionado Copy-on-Write siguen vigentes.

- **Estado:** Aceptado (MVP — Olas 0 a 3)
- **Issue:** [#3](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/3) (`0.2`)
- **Desbloquea:** `#8` y `#15` (`lane/storage`), `#16` (`lane/storage`), `#17` (`lane/lead`), `#19`, `#20`, `#22`, `#23`, `#24`, `#29`

---

## 1. Contexto

El valor principal del MVP de MedNexo es permitir que médicos y estudiantes registren evoluciones, ingresos y notas clínicas estructuradas directamente en el teléfono, partiendo de plantillas semilla (SOAP, evolución, ingreso) o plantillas personalizadas, con soporte futuro para autocompletado heurístico on-device (`#29`).

Para evitar acoplamiento prematuro al motor de persistencia (que se decide en `#8`) y garantizar que editor (`#19`, `#20`), almacenamiento (`#15`, `#16`), exportación/importación (`#23`, `#24`, `#39`) e IA on-device compartan la misma semántica, se fija un **modelo lógico único y sus reglas de versionado**.

---

## 2. Decisión

### 2.1 Alcance de Entidades en el MVP

- **No existe entidad `Paciente` en el MVP:** La unidad raíz del dominio clínico local es la **`Nota`**.
  - Si el profesional necesita identificar a quién corresponde la nota dentro del teléfono, utiliza el título de la nota o los campos de la plantilla.
  - Esto evita complejidad de deduplicación/fusión de historias en el MVP y deja abierta la incorporación opcional de `patient_local_id` en una migración futura de esquema.
- **Todas las entidades viven exclusivamente en la BD local cifrada** definida en el [ADR 0005](0005-local-first-cifrado.md).

### 2.2 Modelo Lógico

```text
Template (identidad lógica de la plantilla)
  └── 1..N TemplateVersion (snapshot inmutable de estructura)
             ├── 0..N SectionDefinition (agrupación visual opcional)
             └── 1..N FieldDefinition (campos tipados y ordenados)

Note (instancia clínica ligada a una TemplateVersion exacta)
  └── 1..N NoteFieldValue (valores tipados por field_key)
```

#### `Template`
| Atributo | Tipo | Descripción |
|---|---|---|
| `id` | `UUIDv7` | Identificador único local, ordenable cronológicamente. |
| `slug` | `string?` | Identificador estable para plantillas semilla (ej. `soap`, `evolucion`, `ingreso`); `null` en plantillas de usuario. |
| `origin` | `enum` | `seed` \| `user`. |
| `current_version` | `int` | Última versión activa (`1, 2, ...`). |
| `archived_at` | `datetime?` | Soft-archive: oculta para nuevas notas sin romper notas existentes. |
| `created_at` / `updated_at` | `datetime` | Timestamps UTC ISO-8601. |

#### `TemplateVersion` (inmutable una vez referenciada por una `Note`)
| Atributo | Tipo | Descripción |
|---|---|---|
| `id` | `UUIDv7` | Identificador único de la versión. |
| `template_id` | `UUIDv7` | Referencia a `Template`. |
| `version` | `int` | Número secuencial por plantilla (`1, 2, ...`). |
| `contract_version` | `int` | Versión del contrato de estructura/serialización (`1`). |
| `title` | `string` | Nombre visible de la plantilla en esa versión. |
| `description` | `string?` | Descripción breve opcional. |
| `sections` | `SectionDefinition[]` | Lista ordenada opcional de secciones (`{ key, title, order }`). |
| `fields` | `FieldDefinition[]` | Lista ordenada de definiciones de campo. |
| `created_at` | `datetime` | Timestamp UTC ISO-8601. |

#### `FieldDefinition` (Contrato `v1`)
| Atributo | Tipo | Descripción |
|---|---|---|
| `key` | `string` | Identificador estable del campo dentro de la plantilla (`snake_case`). **No cambia** aunque se edite `label`. |
| `label` | `string` | Etiqueta legible mostrada en UI y PDF. |
| `description` | `string?` | Descripción semántica breve opcional (usada por el extractor ML schema-aware `#60` para generalizar a plantillas de usuario). |
| `placeholder` | `string?` | Texto guía opcional en el formulario (`#20`). |
| `section_key` | `string?` | Referencia opcional a `SectionDefinition.key`. |
| `order` | `int` | Posición dentro de la plantilla o sección. |
| `type` | `enum` | **`text`**, **`multiline`**, **`number`**, **`date`**, **`datetime`**, **`select`**, **`boolean`**, **`multiselect`**. |
| `subtype` | `enum?` | Refinamiento opcional para `text` (ej. `identifier` para cédula/nº de historia, proyectado 1:1 a `mednexo-ml`). |
| `required` | `bool` | Indica si el editor exige valor para finalizar la nota (`finalized`). |
| `unit` | `string?` | Unidad opcional para `number` (ej. `mmHg`, `lpm`, `kg`, `°C`). |
| `pii` | `bool?` | Marca opcional de campo con datos identificables (por defecto `false`; usada por DeID y `#67`/`#60`). |
| `options` | `Option[]?` | Requerido para `select` y `multiselect`: `[{ "value": "...", "label": "...", "synonyms"?: [...] }]`. |
| `validation` | `object?` | Reglas opcionales (`min`, `max`, `max_length`, `integer`, `pattern`). |
| `ai_hints` | `string[]?` | Pistas semánticas opcionales reservadas para el mapeo heurístico on-device (`#29`). |
| `default_value` | `any?` | Valor inicial opcional compatible con `type`. |

> **Actualización (`#17`):** Los JSON Schemas Draft 2020-12 canónicos del Contrato `v1` viven en [`packages/contracts/schemas/template.v1.schema.json`](../../packages/contracts/schemas/template.v1.schema.json), [`note.v1.schema.json`](../../packages/contracts/schemas/note.v1.schema.json) y [`ml-extraction.v1.schema.json`](../../packages/contracts/schemas/ml-extraction.v1.schema.json), manteniendo 100 % de retrocompatibilidad con `dev-seed.json` y alineación 1:1 con `mednexo-ml` (`#60`/`#67`).

#### `Note` y `NoteFieldValue`
| Atributo | Tipo | Descripción |
|---|---|---|
| `id` | `UUIDv7` | Identificador único de la nota. |
| `template_id` | `UUIDv7` | Plantilla origen. |
| `template_version` | `int` | Versión exacta de `TemplateVersion` con la que se creó la nota. |
| `title` | `string` | Etiqueta corta libre en el dispositivo (ej. motivo, cama o iniciales). |
| `status` | `enum` | `draft` \| `finalized`. |
| `values` | `NoteFieldValue[]` | Lista/mapa de valores indexados por `field_key`. |
| `created_at` / `updated_at` | `datetime` | Timestamps UTC ISO-8601. |
| `deleted_at` | `datetime?` | Soft-delete opcional previo a purga definitiva. |

Cada `NoteFieldValue` contiene:
- `field_key` (`string`): coincide con `FieldDefinition.key`.
- `field_type` (`enum`): tipo congelado al guardar para resiliencia en lectura/exportación.
- `value`: valor tipado según `field_type` (`string`, `number`, `bool`, `YYYY-MM-DD` o `string[]`).
- `source` (`enum`, opcional por defecto `manual`): `manual` \| `asr` \| `ocr` \| `pdf_import` (trazabilidad local en Ola 3; nunca sale del teléfono).

### 2.3 Tres Ejes de Versionado Independientes

1. **`db_schema_version` (BD local, `#15`):**
   - Entero incremental (`1, 2, 3...`) gestionado por migraciones transaccionales *forward-only*.
   - Al actualizar la APK, la app migra el esquema sin perder notas previas.
2. **`contract_version` (Contrato de plantilla/campo, `#17`):**
   - Entero (`1` inicial) que describe la estructura JSON canónica de `TemplateVersion` y `Note`.
   - Permite validar compatibilidad al importar backups `.mnx` (`#39`) o plantillas entre versiones de la app.
3. **`template_version` (Versionado Copy-on-Write de plantillas):**
   - Cada `Note` queda fijada a `(template_id, template_version)` en el momento de su creación.
   - Si el usuario edita una plantilla que **aún no tiene notas asociadas**, puede actualizarse la versión en curso; si **ya tiene notas asociadas**, toda edición estructural (agregar/quitar/reordenar campos, cambiar tipo u opciones) crea automáticamente una nueva `TemplateVersion` con `version + 1` (Copy-on-Write).
   - **Actualización de plantillas semilla (`#22`):** si una actualización de la app mejora una plantilla semilla (`slug`), se inserta una nueva `TemplateVersion` semilla sin sobrescribir notas previas ni plantillas personalizadas por el usuario.

### 2.4 Búsqueda Local (`#16`)

- Toda indexación de búsqueda (por ejemplo FTS5 sobre `title` y valores de texto de `NoteFieldValue`) debe residir **dentro de la misma base de datos cifrada**, sin índices auxiliares en texto plano.

---

## 3. Ejemplo Canónico (Contrato `v1`)

```json
{
  "contract_version": 1,
  "template_id": "01950f3a-1b2c-7d8e-9f01-23456789abcd",
  "slug": "soap",
  "version": 1,
  "title": "Nota SOAP",
  "sections": [
    { "key": "s", "title": "Subjetivo", "order": 1 },
    { "key": "o", "title": "Objetivo", "order": 2 }
  ],
  "fields": [
    {
      "key": "motivo_consulta",
      "label": "Motivo de consulta",
      "section_key": "s",
      "order": 1,
      "type": "multiline",
      "required": true,
      "ai_hints": ["motivo", "refiere", "consulta por"]
    },
    {
      "key": "ta_sistolica",
      "label": "TA Sistólica",
      "section_key": "o",
      "order": 2,
      "type": "number",
      "unit": "mmHg",
      "required": false,
      "validation": { "min": 40, "max": 300 }
    },
    {
      "key": "fiebre",
      "label": "Presenta fiebre",
      "section_key": "o",
      "order": 3,
      "type": "boolean",
      "required": false
    }
  ]
}
```

---

## 4. Consecuencias

- **Positivas:**
  - Las notas históricas son siempre legibles e íntegras aunque el médico evolucione sus plantillas con el tiempo.
  - El contrato `v1` ya cubre tipos booleanos, multiselección y secciones sin necesidad de romper compatibilidad al crear plantillas clínicas reales (`#22`).
  - El spike `#8` puede comparar `Drift + SQLCipher` vs `Isar` contra un modelo lógico cerrado y estable.
- **Negativas / Trade-offs:**
  - Mantener versiones inmutables de `TemplateVersion` ocupa ligeramente más espacio local, despreciable frente al volumen clínico en texto.
  - Exige que `#17` implemente validación estricta de `contract_version` y `FieldDefinition` compartida entre editor, storage e import/export.
