# ADR 0008 — Recorte del Backend MVP y Protocolo de Reactivación de IA de Servidor

> **Actualización 2026-12-05:** el [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) actualiza §2.3: la IA de servidor se activa por fases con texto seudonimizado, mapping local, TEE para proveedores externos, cuotas y revisión de privacidad. El gate `SERVER_AI_ENABLED` y las garantías de no retención siguen vigentes.

> **Actualización 2026-12-05 (ADR 0018):** el protocolo de activación se amplía con nube ZK, media transitoria para OCR/ASR de PWA y sincronización cifrada. Ver [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md).

- **Estado:** Aceptado (MVP — Olas 0 a 3)
- **Issue:** [#5](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/5) (`0.4`)
- **Depende de:** [ADR 0005](0005-local-first-cifrado.md), [ADR 0007](0007-telemetria-pii-free.md)
- **Desbloquea:** `#10` (`auth recortado`), `#11` (`VPS/deploy`), `#12` (`métricas y errores sin PII`)

---

## 1. Contexto

Bajo el pivote local-first estricto ([ADR 0005](0005-local-first-cifrado.md)), los datos clínicos viven exclusivamente cifrados en el teléfono y el servidor no almacena PII de pacientes ni texto clínico.

En Fase 1 el backend requería `Postgres + Redis + MinIO + Worker + servicios Python` incluso para arrancar la API Go, lo cual:
1. Exponía rutas clínicas (`/v1/jobs`, `/v1/deid/scan`) y creaba tablas (`jobs`, `job_mappings`, `deid_events`) innecesarias para el MVP.
2. Elevaba el consumo mínimo de infraestructura de despliegue para el VPS del MVP (`#11`).

Al mismo tiempo, el proyecto prevé poder **reintegrar IA en servidor en etapas avanzadas post-MVP** (por ejemplo análisis de mayor cómputo o RAG clínico), por lo que conviene mantener esos módulos **dormidos en el repositorio** y no eliminarlos.

---

## 2. Decisión

### 2.1 Qué queda activo vs qué se apaga en el MVP (`SERVER_AI_ENABLED=false`)

Se introduce el interruptor maestro **`SERVER_AI_ENABLED`** en `apps/api/internal/config` con valor por defecto **`false`**:

| Componente / Capa | MVP (`SERVER_AI_ENABLED=false`) | Dormido (solo `SERVER_AI_ENABLED=true`) |
|---|---|---|
| **Contenedores (`compose.yaml`)** | `postgres` (384 MB) + `api` (256 MB) = **~640 MB RAM** | `redis`, `minio`, `worker`, `ai-ocr`, `ai-asr` (`--profile ocr\|asr\|all`) |
| **Rutas HTTP (`router.go`)** | `/healthz`, `/readyz`, `/v1/auth/*`, `/v1/me`, `/v1/capabilities` (todos `disabled`) + futuras `#10` y `#12` | `/v1/jobs`, `/v1/jobs/{id}`, `/v1/deid/scan` (**no montadas → `404` en MVP**) |
| **Migraciones Postgres** | `migrations/core/` (`users`, `refresh_tokens`, `audit_log`) | `migrations/server_ai/` (`jobs`, `job_mappings`, `deid_events`) |
| **Dependencias de arranque** | Solo Postgres | Postgres + MinIO + Redis/asynq + `aiclient` |
| **Comando `Makefile`** | `make up` (alias `make up-core`) | `make up-ai`, `make up-ocr`, `make up-asr` |

### 2.2 Garantías Técnicas del Camino MVP Sin Texto Clínico

1. **Sin rutas de ingesta clínica:** Con `SERVER_AI_ENABLED=false`, el router Go no registra `/v1/jobs` ni `/v1/deid/scan`; cualquier petición (incluso con JWT válido) recibe `404 Not Found`.
2. **Sin tablas clínicas en Postgres MVP:** `migrations/core/` únicamente crea tablas de cuenta y auditoría mínima sin PII (`users`, `refresh_tokens`, `audit_log`). Las pruebas unitarias (`migrations/embed_test.go`) verifican que ninguna migración `core` cree `jobs`, `job_mappings` o `deid_events`.
3. **Sin almacenamiento de objetos ni colas:** `cmd/api/main.go` no conecta a MinIO ni Redis en modo MVP; `cmd/worker/main.go` rechaza arrancar si `SERVER_AI_ENABLED != true`.
4. **Compatibilidad limpia:** `GET /v1/capabilities` sigue respondiendo `200` con `ocr`, `asr` y `deid` en `{enabled: false, healthy: false}` sin exponer ni recibir PII.

### 2.3 Protocolo Obligatorio para Reactivar IA de Servidor (Post-MVP)

Si en una etapa avanzada se decide reactivar procesamiento de IA en servidor sin violar los ADRs [0003](0003-anonimizacion-tres-puertas.md), [0005](0005-local-first-cifrado.md) y [0007](0007-telemetria-pii-free.md), deben cumplirse **todos** estos requisitos antes de activar `SERVER_AI_ENABLED=true` en producción:

1. **Validación de anonimización (Puerta 1–3, ADR 0003):**
   - Ejecutar `make bench-deid-hard` y adjuntar evidencia en PR con **0 fugas** y recall ≥ 0.98 en identificadores directos.
2. **Consentimiento y transparencia:**
   - Habilitar **opt-in explícito** en la pantalla de privacidad de la app (desactivado por defecto) explicando qué se envía y su TTL.
   - Actualizar previamente la Política de Privacidad y la sección *Data Safety* de Google Play (`#38`).
3. **Endurecimiento operativo:**
   - Configurar TLS extremo a extremo (Caddy/HTTPS) y `MAPPING_KEY` propio de 32 bytes aleatorios (prohibido derivar de `JWT_SECRET` en producción).
   - Verificar borrado inmediato de artefactos en MinIO tras completar cada job y expiración automática TTL ≤ 1 h tanto en MinIO como en `job_mappings`.
   - Confirmar que `logx` mantiene 0 cuerpos HTTP, transcripciones ni mapeos en logs.
4. **Activación controlada:**
   - Levantar con `make up-ocr`, `make up-asr` o `make up-ai` (que establecen `SERVER_AI_ENABLED=true` y activan los perfiles Docker necesarios), aplicando automáticamente `migrations/server_ai/`.
5. **Blindaje del servicio de IA (#128):**
   - `AI_TOKEN` de al menos 32 bytes aleatorios; el servicio falla al arrancar con token vacío, corto o de ejemplo.
   - Servicios de IA solo en la red Docker `ai` (`internal: true`), sin puertos publicados en operación normal.
   - Límites de subida con `Content-Length` verificado antes de leer y cuota durante el volcado a disco; rate limiting por token e IP.
   - `debug=true` rechazado fuera de `MEDNEXO_ENV=dev` y health endpoints sin detalles internos.
   - Ver [`docs/ai-service-hardening.md`](../ai-service-hardening.md).

---

## 3. Consecuencias

- **Positivas:**
  - El despliegue en VPS (`#11`) requiere menos de 1 GB de RAM para `api + postgres`, reduciendo costes y superficie de ataque.
  - Auditoría de Postgres para el corte de beta (`#44`) trivialmente verificable: no existen tablas clínicas ni endpoints de subida de archivos.
  - `services/ai`, `worker`, `aiclient` y `blob` permanecen compilando y probados en el repo para futura reintegración sin reescribir infraestructura.
- **Negativas / Trade-offs:**
  - Los scripts E2E orientados a OCR/ASR en servidor (`scripts/e2e.sh`) requieren levantar explícitamente `make up-ai` (o `make up-ocr`/`make up-asr`) en lugar de `make up`.
