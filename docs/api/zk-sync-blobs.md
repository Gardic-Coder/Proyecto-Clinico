# API Zero-Knowledge de blobs cifrados y sincronización v2 (#253 / E7-07)

## 1. Esquema de base de datos (`0007_encrypted_entities.sql`)

La tabla `encrypted_entities` almacena exclusivamente **metadatos mínimos y criptogramas opacos** cifrados en cliente (AES-256-GCM):

| Columna | Tipo | Restricción / Propósito |
|---|---|---|
| `user_id` | `uuid` | Propietario (`REFERENCES users(id) ON DELETE CASCADE`), aislamiento estricto anti-IDOR |
| `entity_type` | `text` | Enum estricto: `patient`, `encounter`, `note`, `fragment`, `template`, `anchor` |
| `entity_id` | `text` | Identificador opaco (1..128 chars alfanuméricos / `-` / `_` / `.`) |
| `version` | `bigint` | Versión monotónica (>= 1) para concurrencia optimista |
| `key_version` | `integer` | Versión de clave de contenido cliente (>= 1); el servidor nunca ve MK/KEK |
| `ciphertext` | `bytea` | Contenido clínico cifrado en cliente (máx. 2 MiB por entidad) |
| `iv` | `bytea` | Nonce AES-GCM (12 bytes exactos) |
| `auth_tag` | `bytea` | Tag de autenticación GCM (16 bytes exactos) |
| `size_bytes` | `integer` | Tamaño en bytes para cálculo de cuota por usuario |
| `updated_at` | `timestamptz` | Marca temporal de última escritura |
| `deleted_at` | `timestamptz` | `NULL` si activa; timestamp si tombstone |
| `seq` | `bigserial` | Cursor monotónico por evento para pull incremental |

**Prohibido por contrato:** columnas `title`, `content`, `body`, `clinical_text`, `patient_name`, índices de búsqueda sobre contenido o claves de descifrado en el servidor.

## 2. Endpoints (`/v1/sync/entities`)

Todas las rutas requieren JWT válido (`Authorization: Bearer ...`), aplican `Cache-Control: no-store, no-cache, must-revalidate, private`, rate limit dedicado (`120 req/min` por IP) y CSRF double-submit en clientes PWA.

- **`PUT /v1/sync/entities/{type}/{id}`**
  - Cuerpo estricto (`DisallowUnknownFields`): `{base_version, key_version, ciphertext, iv, auth_tag}` (acepta también cabecera `If-Match: "<version>"`).
  - Concurrencia optimista: si `current_version != base_version`, responde **`409 Conflict`** con `{"error": {...}, "remote": <blob actual>}` sin sobrescribir la primera escritura.
  - Cuota por usuario: por defecto 50 MiB / 10 000 entidades (`413 quota_exceeded` si se supera).
  - Auditoría de metadatos únicamente (`entity_type`, `version`, `key_version`, `size_bytes`).
- **`GET /v1/sync/entities?cursor=<seq>&limit=<1..100>`**
  - Pull incremental por cursor (`seq > cursor`) filtrado estrictamente por `user_id`.
  - Respuesta: `{"items": [...], "next_cursor": "...", "has_more": bool}`.
- **`GET /v1/sync/entities/{type}/{id}`**
  - Devuelve el blob cifrado del propietario autenticado (`404` si no existe o pertenece a otro usuario).
- **`DELETE /v1/sync/entities/{type}/{id}`**
  - Registra tombstone (`deleted_at = now()`, `ciphertext = ''`, `size_bytes = 0`, `version = version + 1`, avanza `seq`), respetando `If-Match` / `base_version`.
  - `Store.PurgeExpiredTombstones(ctx, retention)` purga definitivamente tombstones vencidos.
