# Runbook de gestión y rotación de claves (#132 / SEC-11)

## 1. Separación de dominios mediante HKDF-SHA256

El servidor **nunca reutiliza** directamente el secreto maestro en bruto entre subsistemas. Todas las claves operativas se derivan mediante HKDF-SHA256 (`cryptox.DeriveDomainKey`) con etiquetas de dominio explícitas:

| Dominio HKDF | Etiqueta (`info`) | Uso |
|---|---|---|
| Firma JWT | `mednexo-jwt-signing-v1` | Firma/verificación HS256 de access tokens (`kid`, `jti`, `aud="mednexo-api"`, `iss="mednexo"`) |
| Auditoría IP | `mednexo-audit-ip-v1` | HMAC-SHA256 de direcciones IP en `audit_log` |
| Códigos de reset | `mednexo-reset-code-v1` | HMAC-SHA256 de tokens de recuperación de contraseña |
| Mapeo De-ID | `mednexo-mapping-v1` | Cifrado de tablas de mapeo (`MAPPING_KEY`, independiente fuera de `dev`) |
| Contenido ZK (cliente) | `mednexo-content-envelope-v1` | Envoltorio cliente-side versionado (`key_version`) de Master Key |

**Invariante Zero-Knowledge (Épica 7):** El servidor **nunca** recibe ni custodia la Master Key (MK), KEK derivada de contraseña ni la Recovery Key del usuario en claro. Solo persiste sobres cifrados `WrappedContentKeyMetadata` (`key_version >= 1`, `wrap_method`, `AES-256-GCM`).

## 2. Requisitos de entropía y secretos en fichero (`*_FILE`)

- Todos los secretos de producción exigen >= 32 bytes de entropía real (`openssl rand -hex 32`), rechazando prefijos de ejemplo o baja entropía al arranque (`config.Load`).
- `config.Load` admite variables `*_FILE` (ej. `JWT_SECRET_FILE`, `JWT_SECRET_PREVIOUS_FILE`, `MAPPING_KEY_FILE`, `POSTGRES_URL_FILE`, `AI_TOKEN_FILE`, `MINIO_SECRET_KEY_FILE`) para inyección mediante Docker Secrets sin exponer secretos en `env`.

## 3. Procedimiento de rotación sin corte (ventana de convivencia)

### A. Rotación de `JWT_SECRET` (`JWTKeyRing`)
1. **Generar clave nueva:** `openssl rand -hex 32`
2. **Fase 1 (convivencia >= `ACCESS_TTL`, p. ej. 20 min):**
   - `JWT_KEY_ID=v2`
   - `JWT_SECRET=<nueva_clave>` (o `JWT_SECRET_FILE`)
   - `JWT_PREVIOUS_KEY_ID=v1`
   - `JWT_SECRET_PREVIOUS=<clave_anterior>` (o `JWT_SECRET_PREVIOUS_FILE`)
   - Los tokens nuevos salen con header `kid: v2`, `jti` único y `aud: ["mednexo-api"]`. Los tokens activos firmados con `v1` siguen verificándose hasta expirar.
3. **Fase 2 (retirada):** tras superar `ACCESS_TTL`, eliminar `JWT_SECRET_PREVIOUS` y `JWT_PREVIOUS_KEY_ID` y recargar el servicio.

### B. Rotación de `MAPPING_KEY` (`MappingKeyRing`)
1. Configurar `MAPPING_KEY_VERSION=2`, `MAPPING_KEY=<nueva_hex_64>`, `MAPPING_KEY_PREVIOUS_VERSION=1`, `MAPPING_KEY_PREVIOUS=<anterior_hex_64>`.
2. Durante la convivencia, `MappingKeyRing.Open` lee `sealed[0]` y descifra v1 o v2; `Seal` siempre cifra con v2; `Reencrypt` migra registros pendientes.
3. Cuando todos los jobs temporales hayan expirado o re-cifrado, retirar `MAPPING_KEY_PREVIOUS`.

### C. Rotación de Master Key (MK) de contenido Zero-Knowledge (cliente)
1. El cliente genera una nueva MK (`key_version = N+1`), la envuelve localmente con KEK (password) y con la Recovery Key, y envía únicamente los sobres cifrados.
2. Los blobs existentes conservan su `key_version = N` y siguen siendo descifrables mientras el cliente mantenga el historial envuelto de claves o complete la re-encriptación progresiva en segundo plano.
3. En caso de compromiso de contraseña, el usuario rota KEK/MK y opcionalmente re-envuelve la MK desde su Recovery Key sin intervención del servidor.

## 4. Verificación automatizada
```bash
cd apps/api
go test -v ./internal/platform/authn/... ./internal/platform/cryptox/... ./internal/config/... ./internal/httpapi/...
```
