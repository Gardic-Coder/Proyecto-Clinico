# Fragmentos de nota (libreta)

> Referencia: [ADR 0017](adr/0017-modelo-v2-paciente-fragmento-ancla.md) y
> [ADR 0018](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/247)
> (sync cifrada).

## 1. Modelo

`NoteFragment` es la unidad de la libreta. No sustituye a `NoteFieldValue`:
el valor del campo sigue siendo el canónico y el fragmento guarda procedencia,
orden y asignación.

| Campo | Descripción |
|---|---|
| `id` | UUIDv7 local. |
| `note_id` | Nota propietaria. |
| `text` | Texto del fragmento. |
| `start_offset` / `end_offset` | Offsets en el texto original. |
| `source` | `manual`, `asr`, `ocr`, `pdf_import`, `docx_import`. |
| `confidence` | `0..1`. |
| `field_key` | Campo asignado o `null`. |
| `bbox` | Caja normalizada `0..1`. |
| `page` | Página del documento/foto. |
| `order_index` | Orden en la libreta. |
| `revision` | Contador local para sync. |
| `deleted_at` | Tombstone de borrado lógico. |

Contrato: `packages/contracts/schemas/note-fragment.v1.schema.json`.
Fixture: `packages/contracts/fixtures/note-fragment-example.json`.

## 2. Persistencia

- Tabla `note_fragments` en `SchemaV4`.
- `ON DELETE CASCADE` desde `notes`.
- Índices por nota/orden y nota/campo.
- `note_autosave_draft.fragments_json` guarda la libreta temporal.

## 3. Reglas de campo

- `NoteFieldValue` sigue siendo el valor canónico del documento.
- Para `text`/`multiline`, el servicio reconstruye el valor concatenando los
  fragmentos asignados en `order_index`.
- Para campos tipados (`number`, `date`, `select`, `boolean`), el fragmento es
  procedencia; solo se actualiza el valor si el texto valida. Si no, se marca
  `needsReview` (la extracción fina es #239).
- Al reasignar, se reconstruyen el campo origen y el destino para no duplicar.

## 4. Autosave y undo

- `NoteAutosaveDraft.fragments == null` significa “no gestionado por este
  llamador”; el store preserva `fragments_json`.
- `commitNoteAndClearDraft` mueve los fragmentos del draft a `note_fragments`.
- `NoteFragmentService` mantiene undo/redo con un máximo de 50 snapshots.
- La persistencia se hace al guardar/autosave, no en cada undo.

## 5. Sync

- `revision` se incrementa en crear, editar, reasignar, reordenar, fusionar y
  dividir.
- `deleted_at` permite tombstones.
- El mapping de tokens PII no se guarda en el fragmento; solo texto clínico
  cifrado.
- La sincronización cifrada real es #247.

## 6. Validación

```bash
make contracts-check
# o
python3 packages/contracts/validate_schemas.py
```
