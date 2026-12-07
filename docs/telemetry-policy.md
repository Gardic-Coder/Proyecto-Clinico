# Política de Telemetría PII-Free de MedNexo (`v1`)

> Fuente de verdad técnica y auditable para el backend (`#12`), onboarding y ajustes de privacidad (`#36`) y la declaración *Data Safety* de Google Play (`#38`). Alineada con el [ADR 0007](adr/0007-telemetria-pii-free.md).

MedNexo aplica una política **default-deny**: ningún dato clínico ni identificador personal de pacientes sale del dispositivo. El servidor únicamente acepta métricas agregables de uso y reportes técnicos de fallos que cumplan una lista blanca estricta.

---

## 1. Qué SÍ se recolecta

### 1.1 Eventos de actividad (`POST /v1/telemetry/events`)
- **Requiere:** sesión autenticada (`Bearer` JWT) y consentimiento **opt-in explícito** en el cliente (`#36`).
- **Formato:** lote acotado `{"events": [...]}` (`1..50` eventos, máx. `64 KiB`), deduplicado por `event_id`.
- **Campos permitidos:**
  - `event_id` (UUID, idempotencia)
  - `user_id` (UUID interno de la cuenta — derivado exclusivamente del JWT en servidor, nunca enviado en el body)
  - `event_name` (enum cerrado de 19 eventos del catálogo)
  - `occurred_at` (UTC RFC 3339, ventana `[now - 30 días, now + 15 min]`)
  - `app_version` (SemVer), `build_number` (entero), `platform` (`android` \| `ios` \| `web`), `os_major` (ej. `"14"`), `ram_bucket` (`lt_4gb` \| `4_6gb` \| `6_8gb` \| `8_12gb` \| `gt_12gb` \| `unknown`)
  - `properties`: mapa cerrado por evento con **solo enums, booleanos, contadores acotados o slugs oficiales** (ej. `template_origin`, `seed_slug`, `duration_bucket`, `calculator_id` oficial o `"custom"` para calculadoras de usuario, `success`, `fields_accepted_count`).
- **Retención máxima:** **90 días** (purga automática en `#34`).

### 1.2 Reportes de errores (`POST /v1/telemetry/errors`)
- **Requiere:** sesión autenticada (`Bearer` JWT) y activación del interruptor independiente de reportes de fallos en Ajustes de Privacidad.
- **Formato:** objeto único (máx. `32 KiB`), deduplicado por `error_id`.
- **Campos permitidos:**
  - `error_id` (UUID), `user_id` (derivado del JWT), `occurred_at` (UTC RFC 3339)
  - `app_version`, `build_number`, `os_version`, `device_model` (modelo de hardware sanitizado)
  - `screen_route` (patrón de ruta sin IDs literales ni query strings, ej. `/notes/:id`)
  - `error_code` (enum técnico cerrado de 23 códigos)
  - `exception_type` (solo nombre de clase sin mensaje, ej. `DatabaseDecryptionException`)
  - `stack_trace` (máx. `4 KiB` / `40` frames técnicos sanitizados Dart o Android/JVM)
  - `fingerprint` (calculado en servidor como SHA-256 truncado de `error_code + exception_type + top 3 frames` para agrupación en `#35`).
- **Retención máxima:** **60 días** (purga automática en `#34`).

---

## 2. Qué NO se recolecta jamás

| Categoría prohibida | Ejemplos explícitamente bloqueados |
|---|---|
| **Datos clínicos y de pacientes** | Nombres, cédulas, RIF, teléfonos, correos de pacientes, diagnósticos, notas, títulos de notas, valores de campos. |
| **Contenido creado por el profesional** | Nombres/títulos de plantillas personalizadas, nombres de calculadoras personalizadas (`calculator_id` forzado a `"custom"`), términos de búsqueda, nombres de archivo. |
| **Entradas y resultados clínicos** | Valores ingresados o resultados devueltos por calculadoras médicas. |
| **Mensajes de error crudos** | `exception.message`, consultas SQL, rutas locales de archivos (`/data/user/...`, `/storage/emulated/...`), breadcrumbs con inputs del usuario. |
| **Credenciales y red en claro** | Headers `Authorization`, JWTs, contraseñas, claves DEK (`PRAGMA key`) o direcciones IP en claro en tablas de telemetría o logs HTTP. |

---

## 3. Garantías técnicas de cumplimiento

1. **Decodificación estricta (`DisallowUnknownFields`):** cualquier campo fuera de los JSON Schemas [`telemetry-events.v1.schema.json`](../packages/contracts/schemas/telemetry-events.v1.schema.json) y [`telemetry-errors.v1.schema.json`](../packages/contracts/schemas/telemetry-errors.v1.schema.json) —incluido `message`, `text`, `note` o `user_id`— es rechazado con `400 Bad Request`.
2. **Scrubber secundario *fail-closed* en servidor:** escanea `stack_trace`, `screen_route`, `device_model` y slugs buscando correos, teléfonos, cédulas/RIF, rutas locales, JWTs, `PRAGMA key`, SQL y prosa libre. Ante cualquier coincidencia responde `400 Bad Request`, no persiste ningún registro y **nunca registra el payload rechazado ni refleja el valor en la respuesta**.
3. **Logs HTTP sin IP en claro:** `httpx.LogWithIPSecret` registra únicamente `ip_hash` (HMAC-SHA256 con rotación diaria UTC) y `r.URL.Path` (sin query strings ni cuerpos).
4. **Ciclo de vida de cuenta (`DELETE /v1/me`):** las tablas `telemetry_events` y `telemetry_errors` definen `user_id REFERENCES users(id) ON DELETE SET NULL`, desvinculando automáticamente cualquier registro previo al borrar la cuenta.
5. **Verificación continua en CI:** la suite adversaria en [`apps/api/internal/httpapi/telemetry_test.go`](../apps/api/internal/httpapi/telemetry_test.go) inyecta PII sintética en cada PR y valida `400`, 0 filas guardadas y 0 fugas en logs `slog`.
