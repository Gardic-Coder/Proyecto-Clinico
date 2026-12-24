# Informe de Validación de Fórmulas Clínicas y Calidad de IA (#43)

> **Separación explícita:** la Sección 1 valida el motor determinista de calculadoras clínicas (sin cambios ni dependencia de IA). La Sección 2 evalúa precisión, citas, alucinaciones, abstención, sesgos y red-team PII de la IA por plataforma (Android, iOS y PWA).

---

## 1. Validación de Fórmulas Clínicas (Motor Determinista)

- **Alcance:** catálogo oficial de calculadoras clínicas en `apps/mobile/lib/calculators/` (IMC, PAM, TFG CKD-EPI, Cockcroft-Gault, CHA2DS2-VASc, HAS-BLED, CURB-65, Glasgow, Wells TVP/TEP, Anion Gap, Corrección de sodio, Osmolaridad, Parkland, qSOFA, entre otras).
- **Verificación automatizada:** suite completa `flutter test --no-pub test/calculators/` (7 archivos de prueba cubriendo motor de expresiones, políticas de redondeo, registro de unidades, validador de rangos fisiológicos, catálogo completo e interfaz).
- **Invariantes comprobados:**
  - Conversión exacta de unidades clínicas (mg/dL ↔ mmol/L, lb ↔ kg, cm ↔ m).
  - Rechazo de entradas fuera de rango fisiológico o división por cero.
  - Política de redondeo determinista sin deriva de punto flotante.

---

## 2. Evaluación de IA por Plataforma y Escenario

| Capacidad | Android (local / Plus) | iOS nativo | PWA (server-AI) | Resultado verificado |
|---|---|---|---|---|
| **OCR + BBox** | ML Kit on-device / server-AI | Vision / server-AI | Server-AI (`POST /v1/ai/media/ocr`) | BBox normalizado `[0..1]`, página exacta, borrado efímero al leer (`#255`) |
| **ASR (Dictado)** | On-device / server-AI | On-device / server-AI | Server-AI MP4/AAC Safari + WebM/Opus Chrome | Validación magic bytes + WAV 16 kHz mono + `503` controlado sin ffmpeg (`#255`) |
| **Mapeo heurístico + spans servidor** | Heurístico local + `/v1/ai/map-template` | Heurístico local + `/v1/ai/map-template` | Heurístico local + `/v1/ai/map-template` | **0 % valores no substring**, **0 % alteración de dígitos** (`VerifyAndFilterMappings`, `#230`) |
| **Consulta clínica RAG** | DLC local / `/v1/ai/rag/query` | DLC local / `/v1/ai/rag/query` | `/v1/ai/rag/query` (sin DLC local) | **100 % respuestas con >= 1 cita verificable**; **100 % abstención** sin evidencia (`#233`) |

### 2.1 Casos de alucinación, baja confianza y revisión de sesgos
1. **Alucinación de extracción (valores inventados):** `VerifyAndFilterMappings` descarta automáticamente cualquier valor que no sea substring literal exacto del texto fuente y devuelve el campo vacío (`TestMapTemplateSpansInvariantsHallucinationRejectionAndQuotas`).
2. **Alteración numérica (ej. `140/85` → `140/88`):** descartado automáticamente; nunca se sobrescribe un dato clínico con un dígito modificado.
3. **Baja confianza / falta de evidencia RAG (`score < 0.25`):** abstención segura `"No encontrado"` sin invocar el LLM; intentos de diagnóstico directo o prescripción bloqueados por `clinical_safety_guard`.
4. **Revisión de sesgos:** prompts de extracción y consulta estrictamente basados en evidencia citada sin variables demográficas no solicitadas; entradas siempre seudonimizadas (`[PACIENTE_1]`) antes de alcanzar cualquier modelo externo, reduciendo sesgos por nombre o procedencia.

### 2.2 PII Red-Team (Android, iOS, PWA)
- **Suite automatizada:** `apps/api/internal/piigateway/redteam_test.go` (`TestPIIRedTeamZeroLeaks`) + `apps/mobile/test/security/security_regression_suite_test.dart`.
- **Resultado:** **0 fugas PII** sobre 10 vectores adversarios (nombres tras títulos, cédulas/DNIs, teléfonos internacionales, emails, fechas ISO/barra, direcciones urbanas y payloads mixtos con tokens canónicos).

### 2.3 Coste y latencia estimados por plataforma
- **Local (Android/iOS Light y Offline Plus):** coste servidor `\$0.00`; latencia heurística `< 50 ms`.
- **Server-AI (Android/iOS Plus y PWA):** mapeo spans `~\$0.00067` (p95 objetivo `<= 2.5 s`); consulta RAG `~\$0.00160` (p95 objetivo `<= 3.5 s`); media ASR/OCR `\$0.00` LLM (solo cómputo worker efímero, p95 `<= 4.0 s`).

---

## 3. Revisión Clínica (Acta de Firma)

| Rol | Alcance revisado | Estado |
|---|---|---|
| Ingeniería / QA automatizado | Calculadoras (`test/calculators/`), PII Red-Team (`0` fugas), invariantes de alucinación/citas | **Aprobado automáticamente** (`@LeMans10`) |
| Revisión clínica médica | Validación de catálogo de calculadoras y protocolo de abstención segura | Pendiente firma clínica final previa a apertura pública masiva |
