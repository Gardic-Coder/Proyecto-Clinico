# ADR 0007 — Lista Blanca de Egresos y Reglas de Telemetría PII-Free

- **Estado:** Aceptado (MVP — Olas 0 a 3)
- **Issue:** [#3](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/3) (`0.2`)
- **Desbloquea:** `#5` y `#10` (`lane/backend`), `#12` (`lane/backend`), `#34` (`lane/backend`), `#36` (`lane/app`), `#38` (`lane/app`)

---

## 1. Contexto

Bajo el modelo local-first estricto ([ADR 0005](0005-local-first-cifrado.md)), el backend MVP únicamente gestiona autenticación de cuentas profesionales, métricas agregables de uso y reportes técnicos de fallos.

Para evitar fugas accidentales de datos clínicos o de identidad de pacientes a través de analítica, stack traces o logs HTTP, se establece una política **default-deny**: **todo dato que no figure explícitamente en la lista blanca tiene prohibido salir del teléfono**.

---

## 2. Decisión

### 2.1 Lista Blanca de Egresos (Todo lo Demás Prohibido)

En el MVP (Olas 0–3), ningún texto clínico, audio, imagen, PDF ni dato de paciente sale del dispositivo. Únicamente pueden enviarse por **HTTPS/TLS**:

| Categoría | Rutas API | Datos Permitidos (Lista Blanca) | Explícitamente Prohibido |
|---|---|---|---|
| **1. Cuenta del profesional** (`#10`) | `/v1/auth/register`, `/v1/auth/login`, `/v1/auth/refresh`, `/v1/auth/logout`, `/v1/me` | `email` de la cuenta, `password` (solo en tránsito TLS, hasheada en servidor), JWT / `refresh_token`. | Datos de pacientes, texto clínico, metadata de notas locales. |
| **2. Métricas de actividad** (`#12`) | `POST /v1/telemetry/events` | `event_id` (UUID), `user_id` (UUID de cuenta), `event_name` (enum cerrado), `occurred_at` (UTC), `app_version`, `build_number`, `platform`, `os_major`, `ram_bucket`, y `properties` tipadas (enums, bools, contadores, buckets de duración). | Texto libre, títulos o contenido de notas, nombres de plantillas creadas por el usuario, términos de búsqueda, valores o resultados de calculadoras clínicas, nombres de archivos. |
| **3. Reportes de error** (`#12`) | `POST /v1/telemetry/errors` | `error_id` (UUID), `user_id` (UUID de cuenta), `occurred_at` (UTC), `app_version`, `build_number`, `os_version`, `device_model`, `screen_route` (patrón de ruta sin IDs, ej. `/notes/:id`), `error_code` (enum interno), `exception_type` (nombre de clase), `stack_trace` (solo frames de código sanitizados). | `exception.message` crudo (puede incluir consultas SQL, texto OCR o nombres), variables locales, breadcrumbs con inputs, headers `Authorization`, payloads HTTP, capturas de pantalla. |
| **4. IA remota (post-MVP)** | Deshabilitada en MVP (`#5`) | Reactivable solo post-MVP bajo opt-in explícito y cumpliendo [ADR 0003](0003-anonimizacion-tres-puertas.md). | Envío de audio/imagen/texto clínico sin puerta DeID verificada. |

### 2.2 Catálogo Inicial de Eventos Permitidos (`event_name`)

Solo se aceptan eventos de este catálogo cerrado (extensible únicamente mediante PR revisado por `lane/lead` y `lane/backend`):

- **Ciclo de vida y privacidad:** `app_opened`, `onboarding_completed`, `privacy_settings_updated`
- **Notas:** `note_created` (`template_origin: seed|user`, `seed_slug: soap|evolucion|ingreso|custom`), `note_saved`, `note_deleted`, `note_exported_pdf`, `note_imported_pdf`
- **Plantillas:** `template_created`, `template_version_created`, `template_archived`
- **Calculadoras:** `calculator_opened`, `calculator_computed` (`calculator_id` del catálogo oficial — **nunca** valores de entrada ni resultado clínico)
- **Almacenamiento local:** `backup_exported`, `backup_restored`, `local_data_wiped`
- **IA on-device (Ola 3):** `ai_asr_run`, `ai_ocr_run`, `ai_mapping_applied` (`engine`, `duration_bucket`, `success`, `fields_accepted_count`)

### 2.3 Reglas de Telemetría PII-Free

1. **Identificador de cuenta (`user_id`) y ciclo de vida (`#10`):**
   - Los eventos y errores enviados por usuarios autenticados se asocian directamente al **`user_id`** (UUID interno de cuenta en Postgres).
   - Al ejecutar el borrado de cuenta (`DELETE /v1/me` en `#10`), el backend **elimina o desvincula (`user_id = NULL`)** todos los registros de métricas y errores asociados a ese usuario, manteniendo el `audit_log` mínimo sin PII durante su ventana de retención.
2. **Consentimiento granular y Opt-In (`#36`):**
   - En el onboarding, las **métricas de uso** son **opt-in explícito** (desactivadas por defecto hasta que el usuario las active con una explicación clara de 1 frase).
   - Los **reportes de errores** cuentan con un interruptor independiente en Ajustes de Privacidad.
   - Si el usuario desactiva cualquiera de los dos interruptores, la app purga inmediatamente la cola local pendiente de ese tipo y deja de capturar/enviar.
3. **API tipada en cliente Flutter (cero mapas libres):**
   - Prohibido exponer funciones del tipo `track(String name, Map<String, dynamic> props)`.
   - Todo evento y reporte de error debe construirse mediante clases selladas / enums tipados en Dart.
   - El cliente aplica un **scrubber local** sobre `stack_trace` y `screen_route` (reemplazo de IDs, rutas de archivo de usuario, correos, teléfonos y cédulas) antes de encolar.
4. **Validación estricta y Scrubber Fail-Closed en Go API (`#12`):**
   - Decodificación JSON con `DisallowUnknownFields()`.
   - Validación contra lista blanca de `event_name`, `error_code` y longitudes máximas por campo.
   - **Scrubber secundario en servidor:** escanea cualquier campo de texto permitido (`stack_trace`, `screen_route`) buscando patrones de PII (emails, teléfonos, cédulas, rutas locales). Si detecta coincidencia o campo desconocido, responde `400 Bad Request` (**fail-closed**) y **nunca registra el payload rechazado en logs**.
5. **Privacidad en red y logs (`logx`):**
   - Prohibido almacenar direcciones IP en claro en tablas de métricas o errores (usar `ip_hash` con salt rotativo diario únicamente en `audit_log` o rate limiting en memoria).
   - `logx` nunca registra bodies HTTP, headers `Authorization`, emails de errores ni payloads de telemetría.
   - Los errores de jobs de IA (`jobs.error`) solo persisten códigos públicos estables (`ocr_failed`, `asr_failed`, `deid_failed`, `job_failed`, etc.). El detalle técnico se registra únicamente en logs del servidor, pasado por el scrubber de PII, y correlacionado con `X-Correlation-ID`.
6. **Retención máxima y purga automática (`#34`):**
   - Eventos crudos de actividad: **90 días** (tras los cuales se purgan, pudiendo conservar contadores agregados diarios sin `user_id`).
   - Reportes de error: **60 días**.
   - `audit_log` de seguridad/cuenta: **180 días**.
7. **Fuente única de verdad para Google Play (`#38`):**
   - La sección *Data Safety* y la Política de Privacidad pública deben reflejar exactamente esta lista blanca y las opciones de opt-in/borrado.

### 2.4 Criterios de Verificación en Código y CI

- **Pruebas adversarias obligatorias en `#12`:** suite de tests en Go (y en el cliente Flutter) que inyecte PII sintética (nombres, cédulas, teléfonos, texto clínico, rutas locales) dentro de `properties`, `stack_trace` y campos extra, verificando que:
  1. El cliente sanitiza o descarta antes de enviar.
  2. La API rechaza con `400` y no persiste ni loguea la PII inyectada.
- **Checklist de PR:** ningún endpoint nuevo puede aceptar campos `text`, `note`, `content`, `message` o `metadata` sin esquema cerrado.

---

## 3. Consecuencias

- **Positivas:**
  - Garantía técnica (no solo documental) de que no entra PII clínica al servidor ni a los logs.
  - Simplifica la auditoría de cumplimiento para Play Store (`#38`) y el panel de métricas (`#35`).
  - Permite depurar fallos reales y medir adopción de funcionalidades clave manteniendo control total del usuario.
- **Negativas / Trade-offs:**
  - Los reportes de error sin `exception.message` crudo exigen que el código defina `error_code` claros y específicos en el cliente.
  - Al ser opt-in en onboarding, el volumen inicial de métricas de uso será menor que con opt-out, priorizando confianza y transparencia médica.
