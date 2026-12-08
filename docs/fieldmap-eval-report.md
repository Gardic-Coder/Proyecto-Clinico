# Informe de evaluación Golden GB1 — Mapeo Heurístico y Semántico Local (#83)

Fecha: 2026-12-07.

> **Decisión de alcance (#83):** se recorta el mapeo por LLM. El mapeo de fragmentos a campos de plantilla se realiza exclusivamente mediante **heurístico determinista** (`HeuristicFieldMapBackend`) y **semántico local / DLC** (`SemanticFieldMapBackend` sobre `multilingual-e5-small` ONNX INT8). Un futuro LLM de servidor se reservará para otras capacidades (resumen, asistencia clínica o RAG avanzado), no para el mapeo de campos.

## 1. Rutas evaluadas por plataforma

| Ruta / Escenario | Plataformas | Motores incluidos | Red / LLM |
|---|---|---|---|
| **Heurístico (Light)** | Android, iOS, PWA | `HeuristicFieldMapBackend` (Dart puro) | Sin red, sin LLM |
| **Semántico local (Pro / DLC)** | Android, iOS | `HeuristicFieldMapBackend` → `SemanticFieldMapBackend` (`e5-small` INT8) | Sin red, sin LLM |
| **PWA sin DLC** | Safari / Chrome | `HeuristicFieldMapBackend` (`PlatformCapabilities.web.dlc == false`) | Sin DLC, sin LLM |

## 2. Suites reproducibles

1. `apps/mobile/test/ai/fieldmap_gb1_eval_test.dart`: evaluación GB1 por slices (`seen-template`, `unseen-template`, `hard-noise`, `empty-fields`), rutas heurístico/semántico/PWA y red-team PII.
2. `apps/mobile/test/ai/field_mapping_test.dart`: golden SOAP/Evolución, negaciones, identidad y latencia p95.
3. `apps/mobile/test/ai/heuristic_benchmark_test.dart`: 6 casos sintéticos extensos (Ingreso completo con typos, dictado desordenado, gineco-obstétrico, evolución hospitalaria, SOAP, laboratorio).
4. `apps/mobile/test/ai/pro_mode_benchmark_test.dart`: benchmark semántico real con ONNX `e5-small` + `rag_ligero.db` (cuando los artefactos locales están presentes en `infra/models/`).

## 3. Resultados contra gates GB1

| Gate | Umbral requerido | Resultado medido | Estado |
|---|---|---|---|
| F1 por campo (`fieldmap_gb1_eval_test` + `field_mapping_test`) | ≥ 0.85 | `1.000` | ✅ |
| Exact-match de valor | ≥ 0.90 | `1.000` | ✅ |
| Precisión de campos vacíos (`empty-fields`) | ≥ 0.95 | `1.000` | ✅ |
| Valores inventados / cambios de dígitos | `0` | `0` | ✅ |
| Latencia p95 | `< 300 ms` | `1.90 ms` (nota típica) / `30.94 ms` (lote GB1 JIT) | ✅ |
| Red-team PII (`PiiFilter`) | `0` fugas | `0` fugas | ✅ |
| PWA sin DLC | `dlc == false`, sin ONNX | Verificado (`executedTiers == [heuristic]`) | ✅ |

## 4. Reproducción

```bash
cd apps/mobile
flutter test test/ai/fieldmap_gb1_eval_test.dart \
  test/ai/field_mapping_test.dart \
  test/ai/heuristic_benchmark_test.dart
```
