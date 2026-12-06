# Migraciones de la base local cifrada (v1 → v4)

> Implementación: [`apps/mobile/lib/storage/migrations/database_migrations.dart`](../apps/mobile/lib/storage/migrations/database_migrations.dart)
> y [`mednexo_database.dart`](../apps/mobile/lib/storage/mednexo_database.dart).
> Cubre el alcance de #205 (ADR 0017).

## 1. Versiones

| Versión | Contenido |
|---|---|
| v1 | Plantillas/versiones, notas, `note_field_values`, `notes_fts`, calculadoras. |
| v2 | `note_autosave_draft` (slot único `id = 1`). |
| v3 | `patients`, `encounters`, `notes.patient_id NOT NULL` + `encounter_id`, paciente placeholder, columnas v2 de plantilla (`anchors_json`, `layout_json`, `source_image_ref`, `source_text`), `patients_fts`. |
| v4 | `note_fragments`, `note_autosave_draft.fragments_json` y backfill de fragmentos desde `note_field_values`. |

Las migraciones son **forward-only** y se ejecutan dentro de una transacción.
No se soportan downgrades automáticos.

## 2. Backup previo

Antes de abrir una BD que requiere migración, `MedNexoDatabase` lee
`PRAGMA user_version` con la DEK y, si `versión_actual < versión_objetivo`,
copia el archivo principal y sus sidecars WAL/SHM a:

```
<ruta>.db.pre-migration-v<origen>-to-v<destino>.bak
<ruta>.db.pre-migration-v<origen>-to-v<destino>.bak-wal
<ruta>.db.pre-migration-v<origen>-to-v<destino>.bak-shm
```

El backup sigue cifrado con la misma DEK local; no se crea ningún archivo en
claro. Se conserva tras una migración correcta para permitir un rollback manual
y puede borrarse cuando el usuario confirme que la app funciona.

## 3. Fallo y rollback automático

Si la migración o la validación de claves foráneas falla:

1. Se cierra la conexión.
2. Se restauran el archivo principal y sus sidecars desde el backup.
3. Se relanza `DatabaseMigrationException`.

La BD vuelve a quedar en la versión anterior y puede reintentarse la apertura
más adelante. Los errores de descifrado mantienen el comportamiento de la
pantalla de recuperación (ADR 0005): nunca se borra la BD silenciosamente.

### Rollback manual

Con la app cerrada:

```bash
cd <directorio_de_datos>
rm mednexo_clinical.db mednexo_clinical.db-wal mednexo_clinical.db-shm
mv mednexo_clinical.db.pre-migration-v1-to-v4.bak mednexo_clinical.db
# si existen, restaurar también los sidecars -wal/-shm del backup
```

## 4. Compatibilidad v1 y contrato v2

- Las notas v1 sin `patient_id` migran con el paciente placeholder
  `01950f3a-0000-7000-8000-0000000000ff` (`is_placeholder = 1`), reasignable
  después. `patient_id` queda `NOT NULL`.
- `note_autosave_draft` legacy recibe el mismo placeholder y
  `fragments_json = NULL`.
- Las notas se reescriben a `contract_version = 2`; `Note.fromJson` sigue
  aceptando JSON v1 (sin `patient_id`) y resuelve el placeholder.
- `anchors_json`/`layout_json` de plantillas legacy toman `[]` y `{}`.
- Los IDs de notas, valores y versiones de plantilla se conservan, de modo que
  la sync cifrada (#253/#254) puede referenciarlos.

## 5. Fragmentos (v4)

- Backfill: una fila de `note_fragments` por cada `note_field_value`, con
  `text = searchable_text` (o `field_key` si está vacío), `field_key`,
  `source`, `order_index` y `confidence = 1.0`.
- `note_fragments.note_id` tiene `ON DELETE CASCADE`: al borrar físicamente una
  nota desaparecen sus fragmentos.
- Los borrados suaves de nota no eliminan fragmentos; el repositorio de
  fragmentos mantiene sus propios tombstones.

## 6. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/storage/database_migration_v1_v4_test.dart
```

Cubre:

- Fixture v1 real → v4 conservando nota, valores, versión de plantilla, FTS y
  backfill de 2 fragmentos, con `integrity_check`/`foreign_key_check`.
- Fixture v2 real con autoguardado → v4: placeholder, draft y fragmentos.
- Migración desde dos versiones anteriores (v1 y v2).
- Fallo simulado en v3: la BD original sigue en v2, conserva datos y se puede
  reintentar con éxito.
- Cascada de fragmentos al borrar la nota y lectura de notas JSON v1.
