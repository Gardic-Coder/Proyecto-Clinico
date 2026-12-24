# Reporte QA 26b — Matriz E2E Multiplataforma (Ingesta, Libreta, Recuadros, Documento, DLC, Cuotas y ZK) (#246)

## 1. Matriz de cobertura ejecutada y verificada

| Flujo QA 26b | Android (4 GB) | iOS nativo | PWA (Safari / Chrome) | Evidencia automatizada |
|---|---|---|---|---|
| **Ingesta (texto, fotos, audio, PDF/DOCX)** | Local + server-AI | Local + server-AI | Server-AI efímero (`MP4/AAC` Safari, `WebM/Opus` Chrome, OCR PNG/JPG) | `apps/api/internal/httpapi/pwa_media_test.go`, `test/e2e/base_clinical_flow_e2e_test.dart` |
| **Libreta inteligente (colores, reasignar, guardar)** | OK (validado en dispositivo físico `#290`) | OK | OK | `test/e2e/base_clinical_flow_e2e_test.dart` |
| **Editor de recuadros y vista documento (PDF/DOCX)** | OK | OK | OK | `test/notes/`, `test/design_system/` |
| **Offline Plus (DLC)** | Compra, restore, validación Ed25519 offline, revocación | Compra, restore, validación Ed25519 offline | **Bloqueado por contrato** (PWA nunca ofrece ni descarga DLC) | `test/billing/offline_plus_license_test.dart`, `test/e2e/qa_26b_matrix_e2e_test.dart` |
| **Cuotas Base/Plus y Kill Switch** | Base agota -> `429` accionable + fallback local; Plus fair use | Base/Plus + fallback local | Base/Plus + degradación a modo solo nube ZK/heurístico | `internal/quotas/quotas_test.go`, `internal/httpapi/router_test.go`, `internal/httpapi/aiops_test.go` |
| **Nube Zero-Knowledge (sync, conflicto 409, tombstones, expulsión storage)** | Convergencia sin duplicados | Convergencia sin duplicados | Recuperación limpia tras expulsión de storage (cookie `HttpOnly` + RAM) | `test/sync/zk_sync_engine_test.dart`, `internal/httpapi/sync_blobs_test.go`, `test/e2e/qa_26b_matrix_e2e_test.dart` |
| **Seguridad y 0 fugas PII** | 0 fugas en logs/telemetría | 0 fugas | 0 tokens en `localStorage`/IndexedDB, CSRF verificado | `test/security/security_regression_suite_test.dart`, `internal/piigateway/redteam_test.go`, `internal/httpapi/web_session_test.go` |

## 2. Presupuesto de memoria y rendimiento (dispositivo 4 GB RAM)
- **Backend MVP:** `<= 640 MB` totales (`postgres` 384 MB + `api` 256 MB, `compose.prod.yaml`).
- **App móvil (4 GB RAM):** ejecución offline fluida con `flutter_secure_storage` / Keystore + SQLite cifrado, caché acotada, sin carga simultánea de modelos LLM en dispositivo.
- **Fallback sin red / sin DLC / sin IA:** probado en `TestServerAIKillSwitchDegradesGracefullyToLocalMode` y `qa_26b_matrix_e2e_test.dart` — la creación y edición de notas y calculadoras clínicas nunca se bloquea.
