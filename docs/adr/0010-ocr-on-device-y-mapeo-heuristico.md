# ADR 0010 — Spike OCR On-Device (`ML Kit Text Recognition`) y Mapeo Heurístico a Campos

- **Estado:** Aceptado (MVP — Olas 0 a 3)
- **Issue:** [#9](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/9) (`0.8`)
- **Depende de:** [ADR 0004](0004-presupuesto-ram.md), [ADR 0005](0005-local-first-cifrado.md), [ADR 0006](0006-modelo-plantilla-nota-campo.md)
- **Desbloquea:** `#27` (`feat(ai): OCR on-device integrado con ML Kit`), `#29` (`feat(ai): extracción/mapeo heurístico a campos de plantilla`) y establece la línea base para `#60` y `#61`

---

## 1. Contexto

El [ADR 0005](0005-local-first-cifrado.md) exige que **ningún dato clínico ni imagen médica salga del teléfono** en el MVP. Antes de integrar OCR y autocompletado en el editor de notas (`#27`, `#29`), el spike `#9` validó en hardware Android real:
1. Compatibilidad de **`google_mlkit_text_recognition` (`1.0.3`, script Latin offline)** con nuestro stack real (**Flutter `3.44.6`**, **AGP `9.0.1`**, **Android 16 / API 36**, `google_mlkit_document_scanner`, `drift + sqlite3mc`, `sherpa_onnx`) y alineación binaria **16 KB (`0x4000`)**.
2. Calidad y latencia real de **ML Kit Text Recognition v2** frente al baseline previo de servidor (Tesseract PSM3).
3. Viabilidad, calidad y latencia de un **mapeador heurístico determinista texto → campos** conforme al Contrato `v1` del [ADR 0006](0006-modelo-plantilla-nota-campo.md) (incluyendo invariante numérico y manejo de negación clínica en español).

---

## 2. Hallazgos del Spike

### 2.1 Integración Android, Peso en APK y Alineación 16 KB (`#37`)
- **Resolución de dependencias:** `google_mlkit_text_recognition 1.0.3` + `google_mlkit_commons 1.0.3` resolvieron con **0 conflictos** frente a `google_mlkit_document_scanner 0.7.2`, `drift 2.35.4`, `sqlite3 3.5.2` (`sqlite3mc`) y `sherpa_onnx 1.13.8`.
- **Compilación Android (`arm64-v8a`):** `flutter build apk --debug -t lib/spike_ocr_main.dart --target-platform android-arm64` compiló sin errores en AGP `9.0.1` + JDK 17.
- **Peso nativo de ML Kit OCR:** `libmlkit_google_ocr_pipeline.so` aporta **`11 MB` sin comprimir** (~4–5 MB comprimido en APK/AAB) para el script Latin 100 % offline (sin descarga adicional al usuario).
- **Auditoría ELF 16 KB (`readelf -lW`):** **9 de 9** librerías nativas `arm64-v8a` en la APK cumplen alineación **16 KB (`0x4000` o `0x10000`)**, incluidas `libmlkit_google_ocr_pipeline.so` (`Align=0x4000`) y `libsqlite3mc.so` (`Align=0x4000`).

### 2.2 Benchmark Real On-Device en Teléfono Android (ML Kit vs Baseline Servidor)

Ejecutado mediante [`apps/mobile/integration_test/ocr_mlkit_spike_test.dart`](../../apps/mobile/integration_test/ocr_mlkit_spike_test.dart) sobre un **Infinix X6885 (Infinix HOT 60 Pro, Android 16 / API 36, `arm64-v8a`, ~8 GB RAM)** usando 20 reportes sintéticos de laboratorio (`bench/fixtures/ocr/lab-000..019.png`) con reconstrucción espacial de filas por coordenadas `Y/X`:

| Métrica | **ML Kit Latin On-Device** *(Infinix X6885)* | Baseline Servidor Tesseract PSM3 (`40` casos) | Diferencia |
|---|---|---|---|
| **Privacidad (datos enviados a red)** | **0 bytes (100 % offline)** | Imagen enviada a API + MinIO | Cumple ADR 0005 |
| **CER medio** | **5.10 %** (`0.0510`) | 7.87 % (`0.0787`) | **−35 % error** |
| **CER mediana** | **4.42 %** (`0.0442`) | 6.58 % (`0.0658`) | **−33 % error** |
| **CER p90** | **8.03 %** (`0.0803`) | 10.87 % (`0.1087`) | **−26 % error** |
| **Recall de términos clínicos** | **94.69 %** | 93.68 % | **+1.01 pp** |
| **Latencia OCR p50** | **363 ms** (`411 ms` total incl. prep `53 ms`) | 3785 ms | **~9.2× más rápido** |
| **Latencia OCR p90** | **511 ms** (`591 ms` total; 1er frame frío `935 ms`) | — | Sub-segundo |
| **Mapeo heurístico sobre salida REAL de ML Kit** | **Exact-F1 `0.9842`** (`218/225` TP, **`0` FP**), `3.82 ms` p50 | N/A | Listo para `#29` |

> **Observación técnica clave:** la reconstrucción espacial de filas en [`LocalOcrService.reconstructSpatialText`](../../apps/mobile/lib/ai/local_ocr_service.dart) fue decisiva en reportes tabulares de laboratorio, donde ML Kit agrupa bloques por columna; al reagrupar líneas por proximidad vertical `centerY` y ordenar por `left`, los pares `Analito → Resultado → Unidad` quedaron alineados permitiendo **`0` falsos positivos** y **`0.9842` Exact-F1** en el mapeador heurístico.

### 2.3 Calidad y Latencia del Mapeo Heurístico (`HeuristicFieldMapper`)

Verificado en [`apps/mobile/test/ai/heuristic_field_mapper_spike_test.dart`](../../apps/mobile/test/ai/heuristic_field_mapper_spike_test.dart) sobre las plantillas canónicas `soap` y `evolucion` de [`dev-seed.json`](../../packages/contracts/fixtures/dev-seed.json) y 40 reportes de laboratorio:

| Suite | Limpio (`F1`) | Con ruido OCR (`F1`) | Falsos positivos en negaciones | Latencia p50 / p95 (Dart) |
|---|---|---|---|---|
| **SOAP + Evolución** (7 tipos ADR 0006) | **1.000** (`57/57`) | **1.000** (`57/57`) | **0** (`afebril`, `sin disnea ni náuseas`, `niega cefalea`) | `1.21 ms` / `7.60 ms` |
| **Panel de Laboratorio** (`40` casos, `480` valores) | **1.0000** (`480/480`) | **1.0000** (`480/480`) | **0** (invariante: cero dígitos mutados) | `1.06 ms` / `3.16 ms` |

### 2.4 Pruebas con Fotos Reales (Cámara sobre Pantalla + Galería en Modo Avión)

Sesión manual ejecutada en el **Infinix X6885 (Android 16)** usando el harness aislado [`apps/mobile/lib/spike_ocr_main.dart`](../../apps/mobile/lib/spike_ocr_main.dart) completamente offline (**Modo Avión**, sin servidor ni inicio de sesión):
- Se ejecutaron **7 capturas reales** combinando fotos de cámara directa sobre la pantalla del PC (bloques SOAP y laboratorio) y fotos reales de la galería del dispositivo.
- **Captura real de alta densidad registrada vía `adb logcat` (`capture=7`, galería, sin PII):**
  - Resolución redimensionada: `2048×1536`, **`51` líneas / `2290` caracteres**, confianza media OCR ML Kit **`0.767`**.
  - Latencia medida: `prep_ms = 753 ms`, `ocr_ms = 802 ms`, **`total_ms = 1555 ms`**, `map_ms = 8.80 ms`.
- **Huella de memoria en vivo (`adb shell dumpsys meminfo`, APK debug):**
  - `Native Heap`: `~95 MB` · `Dalvik Heap`: `~5 MB` · `Graphics`: `~88 MB` · `TOTAL PSS`: `~476 MB` *(incluye sobrecarga de build debug: `libVkLayer_khronos_validation.so` + JIT/Observatory)*.
- **Hallazgo accionable para `#27`:** en fotos de alta resolución de cámara/galería, decodificar y re-codificar el JPEG en Dart (`package:image`) en el isolate principal consumió `753 ms` (casi tanto como ML Kit). En `#27` se debe **omitir la recodificación cuando `image_picker`/`DocumentScanner` ya entreguen una imagen `<= 2048 px` correctamente orientada** y mover cualquier filtro opcional a `Isolate.run(...)` para mantener el total en `< 850 ms` y reducir picos de RAM en equipos de 4 GB.

---

## 3. Limitaciones Observadas

1. **Manuscrito cursivo y fotos muy inclinadas o borrosas:** ML Kit Latin funciona con alta precisión en hojas impresas, pantallas y letra de molde clara, pero degrada en caligrafía cursiva médica poco legible. Mantener siempre el **escáner de documentos ML Kit** (corrección de perspectiva) y edición manual previa al guardado.
2. **Narrativa libre sin etiquetas ni pistas léxicas:** el mapeador heurístico obtiene alta precisión cuando hay encabezados (`Motivo:`, `S:/O:/A:/P:`, `TA: 145/90`, filas de laboratorio) o pistas `ai_hints`, pero en párrafos narrativos totalmente libres sin estructura asignará confianza baja (`needsReview = true`) o dejará el texto en `unmappedLines` para revisión humana. Esto justifica mantener el track futuro de extractor BIO ONNX (`#60`) en Ola 3.
3. **Primer frame en frío:** la primera invocación de ML Kit tras abrir la app tarda ~`935 ms` por inicialización del pipeline nativo; las siguientes estabilizan en `303–417 ms`. Conviene mantener la instancia de `TextRecognizer` reutilizable durante la sesión de captura y cerrarla al salir (`dispose()`).

---

## 4. Decisión (Go / No-Go)

**DECISIÓN: CONTINUAR (`GO`)** con **`google_mlkit_text_recognition` (`TextRecognitionScript.latin` offline) + `HeuristicFieldMapper` determinista con puntuación de confianza** para el MVP (`#27` y `#29`).

### Contrato de entrada para `#27` y `#29`
- **Para `#27` (`OCR on-device integrado con ML Kit`):**
  - Reutilizar [`apps/mobile/lib/ai/local_ocr_service.dart`](../../apps/mobile/lib/ai/local_ocr_service.dart) (redimensionado `<= 2048 px`, borrado garantizado de temporales en `finally`, reconstrucción espacial de filas).
  - Conectar el flujo al escáner ML Kit / cámara / galería dentro del editor de notas sin enviar imágenes al servidor.
  - Medir y validar el comportamiento en hardware de **4 GB de RAM** durante `#27`/`#43`.
- **Para `#29` (`extracción/mapeo heurístico a campos de plantilla`):**
  - Extender [`apps/mobile/lib/ai/heuristic_field_mapper.dart`](../../apps/mobile/lib/ai/heuristic_field_mapper.dart) consumiendo directamente el contrato de plantillas de `#17`, añadiendo detección de cédula/nombre reutilizando [`local_deid.dart`](../../apps/mobile/lib/ai/local_deid.dart) y UI de revisión campo-a-campo que resalte sugerencias con `needsReview == true` (`confidence < 0.70`) sin sobrescribir valores ya editados por el médico.
