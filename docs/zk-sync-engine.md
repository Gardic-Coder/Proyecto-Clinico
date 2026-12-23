# Motor de sincronización cifrada ZK y migración v2 (#254)

> Implementación de referencia en `apps/mobile/lib/sync/`. Compatible con Android, iOS y PWA (sin `dart:io`).

## 1. Arquitectura de cola cifrada y cursor

- **Outbox cifrado (`EncryptedOutboxEntry`):** antes de encolar cualquier cambio local, `ZkSyncEngine.enqueueLocalChange()` cifra el payload con `ZkEntityCipher` (AES-256-GCM + AAD). La cola local nunca almacena texto clínico en claro ni lo expone en logs o `toString()`.
- **Pull incremental por cursor:** `syncNow()` solicita páginas ordenadas (`SyncPullPage`) avanzando `_pullCursor` solo tras aplicar la página, garantizando reanudación idempotente tras caídas de red.
- **Política por plataforma:**
  - Android/iOS: `isMandatory: false` (opt-in en Ajustes).
  - PWA: `isMandatory: true` (nube ZK obligatoria).

## 2. Resolución de conflictos en cliente (`base_version` / 409)

1. **Ediciones en campos disjuntos de una nota:** merge automático campo a campo en `values` sin perder texto ni interrumpir al usuario.
2. **Colisión en el mismo campo o en `NoteFragment`:** se registra un `SyncConflict` en RAM y se muestra mediante `showSyncConflictSheet`, permitiendo elegir:
   - **Conservar ambos** (mantiene el remoto y crea una copia con sufijo determinístico `__conflict_copy`),
   - **Conservar local**, o
   - **Conservar nube**.
3. **Tombstones y borrado en cascada:** `deleteNoteWithCascadeTombstones(noteId)` marca la nota y todos sus fragmentos asociados con `deletedAt`. Si un dispositivo edita una nota ya eliminada remotamente, el conflicto indica `isRemoteTombstone: true`.

## 3. Reintentos con backoff y migración one-time v2

- **Backoff exponencial acotado:** ante errores transitorios de red, `attemptCount` se incrementa y la entrada se aplaza `min(baseBackoff * 2^(n-1), maxBackoff)`.
- **Migración one-time reanudable (`migrateLocalEntitiesV2`):** cifra y sincroniza pacientes, encuentros, notas, fragmentos, plantillas y anclas existentes llevando un checkpoint `migratedEntityKeys` para reanudar sin duplicados si se interrumpe.
