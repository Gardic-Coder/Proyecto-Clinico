# QA 26a — Regresión de flujo clínico base y navegación (#26)

> Matriz de verificación automatizada y manual del flujo base multiplataforma (Android, iOS y PWA). Complementa la suite automatizada en `apps/mobile/test/e2e/base_clinical_flow_e2e_test.dart`.

## 1. Cobertura automatizada (CI / local)

| Flujo 26a | Test automatizado | Estado |
|---|---|---|
| Login / autenticación de sesión | `base_clinical_flow_e2e_test.dart` (E2E 1) | Verde |
| Selección de plantilla oficial → crear y guardar nota en SQLCipher | `base_clinical_flow_e2e_test.dart` (E2E 1) | Verde |
| Exportación PDF 1.4 y DOCX OOXML con verificación de round-trip | `base_clinical_flow_e2e_test.dart` (E2E 1) + `document_export_test.dart` | Verde |
| Calculadora clínica oficial → evaluación determinista | `base_clinical_flow_e2e_test.dart` (E2E 1) | Verde |
| Navegación tabs, búsqueda global, back predecible (`PopScope`) y logout | `base_clinical_flow_e2e_test.dart` (E2E 2) + `navigation_smoke_test.dart` + `navigation_architecture_test.dart` | Verde |
| Sync cifrado ZK entre 2 dispositivos sin duplicados | `base_clinical_flow_e2e_test.dart` (E2E 3) + `zk_sync_engine_test.dart` | Verde |
| Backup `.mnx` cifrado y restore en dispositivo nuevo | `base_clinical_flow_e2e_test.dart` (E2E 3) + `local_backup_restore_test.dart` | Verde |
| PWA: eviction simulada Safari iOS + cero PHI en IndexedDB/CacheStorage | `base_clinical_flow_e2e_test.dart` (E2E 3) + `pwa_shell_and_sw_test.dart` + `web_encrypted_storage_test.dart` | Verde |

## 2. Checklist de verificación en dispositivo físico (4 GB RAM · Android / iOS / PWA)

| Plataforma | Pasos de smoke test manual | Evidencia requerida |
|---|---|---|
| **Android (dispositivo real 4 GB)** | 1) Login → 2) Crear nota desde plantilla SOAP → 3) Guardar y reabrir tras matar proceso → 4) Exportar PDF y abrir hoja de compartir nativa → 5) Abrir calculadora IMC y copiar resultado → 6) Búsqueda global + botón Atrás sin cierre accidental → 7) Verificar `FLAG_SECURE` en vista de nota. | Captura / grabación de pantalla + logcat sin PHI |
| **iOS (nativo / TestFlight)** | Mismo flujo base + swipe-back nativo + SafeArea en notch/Dynamic Island + hoja `UIActivityViewController`. | Captura / grabación de pantalla |
| **PWA (Safari iOS & Chrome)** | 1) Instalar vía "Añadir a pantalla de inicio" → 2) Comprobar icono y modo `standalone` → 3) Activar modo avión y confirmar aviso de app shell offline → 4) Inspeccionar en DevTools que `CacheStorage` y `localStorage` no contienen PHI ni tokens → 5) Borrar datos de sitio y verificar recuperación desde nube ZK. | Capturas DevTools + Safari iOS |

## 3. Registro de bugs detectados y corregidos durante la regresión
- **Corregido (`85ed831`):** Overflow al 200 % de escalado tipográfico en `AppPageHeader` y `AppSectionTile` en viewports de 320–390 dp.
- **Corregido (`25068b3`):** Compatibilidad de `MedNexoWebShell` (`Sin SQLCipher`) y `WebStorageUsage` sin caché inicializada.
- **Corregido (`6c4ec8f`):** Falta de cota superior anti-DoS en `ZkKdfParameters.validate()`.
- **Sin bloqueadores abiertos** en el flujo base 26a.
