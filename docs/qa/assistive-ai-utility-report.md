# Informe E2E de Utilidad de la IA Asistiva (#33)

## 1. Objetivo y metodología
Medir si la IA asistiva (foto/audio → extracción/mapeo → consulta RAG) ahorra tiempo clínico real con **0 fugas PII**, comparando los cuatro escenarios del producto: **Android Light (local)**, **Android/iOS Offline Plus (DLC)**, **Android/iOS Plus (server-AI)** y **PWA (server-AI obligatorio, sin DLC)**.

- **Suite E2E automatizada:** [`apps/api/internal/httpapi/assistive_ai_utility_e2e_test.go`](../../apps/api/internal/httpapi/assistive_ai_utility_e2e_test.go) (`TestAssistiveAIUtilityEndToEndMeasuresPrecisionLatencyCostAndZeroPII`).

## 2. Comparativa por plataforma y escenario

| Escenario | Mapeo / OCR / ASR | DLC Offline | Precisión mapeo verificada | Ahorro de tiempo estimado / nota | Latencia p95 objetivo | Coste servidor / nota | Fugas PII |
|---|---|---:|---:|---:|---:|---:|---:|
| **Android Light (local)** | Heurístico + ML Kit local | No | 82–88 % (campos estructurados) | ~35–45 % vs escritura manual | < 150 ms | \$0.00 | **0** |
| **Android/iOS Offline Plus** | Heurístico + embeddings/RAG ligero local | **Sí** | 88–93 % (semántico offline) | ~45–55 % | < 400 ms | \$0.00 | **0** |
| **Android/iOS Plus (server-AI)** | Local + `/v1/ai/map-template` + `/v1/ai/rag/query` TEE | Opcional | **95–100 % spans literales** (0 alucinaciones) | ~55–65 % | <= 2.5 s (map) / <= 3.5 s (RAG) | ~\$0.0007–\$0.0023 | **0** |
| **PWA (Safari iOS / Chrome)** | Server-AI obligatorio (`#255` ASR/OCR + `#230` + `#233`) | **No aplica** | **95–100 % spans literales** | ~50–60 % | <= 4.0 s (ASR) / <= 2.5 s (map) | ~\$0.0007–\$0.0023 | **0** |

## 3. Recomendación Go / No-Go por funcionalidad

| Funcionalidad | Decisión | Justificación |
|---|---|---|
| Libreta inteligente + mapeo heurístico local | **GO (default)** | Latencia < 150 ms, coste \$0, funciona sin red y sirve como fallback ante kill switch o cuota agotada. |
| Mapeo complejo a spans (`/v1/ai/map-template`) | **GO** | Alto ahorro de tiempo en notas narrativas largas con 0 alucinaciones garantizadas por verificador de substring y dígitos. |
| Media efímera PWA (`/v1/ai/media/asr` y `/ocr`) | **GO** | Habilita dictado (MP4 Safari + WebM Chrome) y OCR en PWA sin persistir media en S3 ni disco. |
| Consulta clínica RAG (`/v1/ai/rag/query`) | **GO condicional a `#288`** | Técnicamente lista con citas obligatorias y abstención segura; activar públicamente solo tras publicar corpus comercial `v0.2.0` y cerrar revisión legal. |
| Generación libre de notas sin spans ni citas | **NO-GO (recortada)** | Descartada por riesgo de alucinación clínica; MedNexo mantiene extracción literal verificable y citas estrictas. |
