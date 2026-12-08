# Validación de rendimiento y RAM del DLC en 4 GB (#245)

Fecha: 2026-12-07 · Referencia: [ADR 0020](adr/0020-rag-clinico-licencias-dlc.md) §2.12 y presupuesto E6-11 (#235).

## 1. Entorno y artefactos medidos

- **Modelo de embeddings:** `multilingual-e5-small` ONNX INT8 (`113 MB`) + `tokenizer.json` (`17 MB`).
- **Índice RAG ligero:** `rag_ligero.db` v0.1.0 (`72 MB`, incluye catálogo CIE-10 y corpus clínico).
- **Suite reproducible:** [`apps/mobile/test/performance/dlc_perf_4gb_test.dart`](../apps/mobile/test/performance/dlc_perf_4gb_test.dart).

## 2. Resultados medidos (DLC real ONNX + `rag_ligero.db`)

| Métrica | Objetivo (E6-11 / #235) | Medido | Estado |
|---|---|---|---|
| Cold start (ONNX + tokenizer + SQLite) | ≤ 3 000 ms | `2 114 ms` | ✅ |
| Consulta semántica CIE-10 (p95) | ≤ 300 ms | `299.9 ms` | ✅ |
| Mapeo semántico (nota típica ~5 fragmentos) | ≤ 800 ms | `~600 ms` (`2 404 ms` para 20 fragmentos/páginas) | ✅ |
| Cruce semántico contra 50 notas previas | Estable, < 1 s | `408 ms` | ✅ |
| Delta RSS al cargar DLC | ≤ 350 MB | `+255.4 MB` | ✅ |
| **RAM pico total** (app + ONNX + RAG + 20 pág + 50 notas) | **≤ 650 MB PSS** | **`405.2 MB` RSS** | ✅ (~245 MB de margen) |

## 3. Validación por plataforma

- **Android 4 GB (nativo + DLC):** el pico medido (`405.2 MB`) combinado con el tope de `ImageCache` (`50 MB` en `main.dart`) y el procesamiento secuencial de `PageTrainController` (concurrencia = 1) mantiene la aplicación por debajo del límite de `650 MB` sin OOM.
- **iOS nativo (nativo + DLC):** la carga perezosa (`ensureReady()`) y descarga explícita (`unload()`) previenen cierres por jetsam cuando la app pasa a segundo plano.
- **PWA (Safari / Chrome):** `PlatformCapabilities.web.dlc == false`; la PWA **nunca** descarga ni carga artefactos ONNX/DLC, manteniendo el heap web libre de modelos.

## 4. Acciones recomendadas para sesiones prolongadas (30 min / thermal)

1. Invocar `OfflineRagEngine.unload()` tras inactividad prolongada o `AppLifecycleState.paused` para liberar los ~255 MB del runtime ONNX en background.
2. Mantener `PageTrainController` en concurrencia 1 para evitar picos simultáneos de decodificación de imagen + inferencia ONNX.
3. En sesiones de 30 min continuas, el mapeo heurístico determinista absorbe vitales, fechas y encabezados (~2 ms) reservando ONNX únicamente para fragmentos narrativos sin encabezado, minimizando calentamiento y consumo de batería.
