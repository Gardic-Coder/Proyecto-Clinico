# Contrato OpenAPI y cliente Flutter para IA de servidor (#234)

- **Especificación OpenAPI 3.1:** [`packages/contracts/openapi/server-ai.v1.yaml`](../../packages/contracts/openapi/server-ai.v1.yaml)
- **Cliente Dart multiplataforma:** [`apps/mobile/lib/ai/server_ai_client.dart`](../../apps/mobile/lib/ai/server_ai_client.dart)

## 1. Endpoints cubiertos (v1)

| Endpoint | Operación | Descripción |
|---|---|---|
| `POST /v1/ai/map` | `mapPseudonymizedFields` | Mapeo semántico texto seudonimizado + esquema de plantilla → sugerencias con confianza y spans |
| `POST /v1/ai/rag/query` | `queryClinicalRag` | Consulta clínica RAG con citas verificadas y abstención segura |
| `GET /v1/ai/quota` | `getServerAiQuota` | Plan activo, cuota diaria restante, reset UTC y estado TEE / kill switch |
| `/v1/sync/blobs` | Referencia | Superficie separada de blobs cifrados Zero-Knowledge (`#253` / `#254`) |

## 2. Compatibilidad multiplataforma y autenticación

- **Android / iOS nativo (`ServerAiAuthMode.bearerToken`):** envía `Authorization: Bearer <jwt>` y `X-API-Contract-Version: 1`.
- **PWA / Web (`ServerAiAuthMode.webCookieWithCsrf`):** usa sesión por cookie `HttpOnly` + cabecera `X-CSRF-Token` (`#256`), sin `dart:io` y sin leer ni persistir tokens en `localStorage`.

## 3. Taxonomía de errores y fallback offline

| HTTP / Código | `ServerAiErrorKind` | Comportamiento en app |
|---|---|---|
| Timeout / error de red | `network` | Fallback automático a heurístico/DLC local |
| `429 quota_exceeded` | `quotaExceeded` | Fallback automático a local + lectura de `Retry-After` |
| `503 tee_unavailable` / `kill_switch_active` | `teeUnavailable` / `killSwitchActive` | Fallback automático a local (nunca llama proveedor sin TEE) |
| `400 pii_detected` | `piiDetected` | Fail-closed: no reintenta ni registra cuerpo |
| `400 validation_error` | `validation` | Error accionable sin fallback silencioso |
| `401` / `403 csrf_invalid` / `403 consent_required` | `unauthorized` / `csrfInvalid` / `consentRequired` | Solicita re-autenticación o consentimiento explícito |
