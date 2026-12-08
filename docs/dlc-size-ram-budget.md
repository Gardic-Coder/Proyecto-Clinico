# Presupuesto de tamaño, almacenamiento y RAM del paquete Offline Plus / DLC (#235)

Fecha: 2026-12-07 · Referencia: [ADR 0020](adr/0020-rag-clinico-licencias-dlc.md) §2.12 y validación #245.

## 1. Medición real por componente (artefactos `v0.1.0`)

| Componente | Objetivo provisional | Medido real | Estado |
|---|---:|---:|---|
| APK base arm64-v8a release (sin DLC) | ≤ 80 MB | `62 MB` (`app-arm64-v8a-release.apk`) | ✅ |
| Modelo embeddings `multilingual-e5-small` ONNX INT8 | ≤ 150 MB | `113 MB` (`model_qint8_avx512_vnni.onnx`) | ✅ |
| Tokenizer (`tokenizer.json`) | Incluido en modelo | `17 MB` (`sentencepiece.bpe.model`: `4.9 MB`) | ✅ |
| RAG ligero comprimido (`rag_ligero_v0.1.0.tar.gz`) | ≤ 150 MB | `37 MB` | ✅ |
| RAG ligero instalado (`rag_ligero.db`, incluye CIE-10 vectorizado) | ≤ 300 MB (+20 MB CIE-10) | `72 MB` | ✅ |
| **Paquete DLC total comprimido** | **≤ 300 MB** | **`167 MB`** (`113 + 17 + 37 MB`) | ✅ |
| **Paquete DLC total instalado** | **≤ 600 MB** | **`202 MB`** (`113 + 17 + 72 MB`) | ✅ |
| **App + DLC instalados** | **≤ 700 MB** | **`264 MB`** (`62 + 202 MB`) | ✅ |
| RAM pico en 4 GB (app + modelo + índice + 20 pág + 50 notas) | ≤ 650 MB PSS | `405.2 MB` RSS (`+255.4 MB` delta DLC) | ✅ |
| Cold start ONNX + tokenizer + SQLite | ≤ 3.0 s | `2.11 s` (`2 114 ms`) | ✅ |
| Consulta semántica CIE-10 p95 | ≤ 300 ms | `299.9 ms` | ✅ |
| Mapeo semántico por nota típica (~5 fragmentos) | ≤ 800 ms | `~600 ms` (`2 404 ms` en estrés de 20 fragmentos) | ✅ |

## 2. Presupuesto por plataforma

- **Android 4 GB (nativo + DLC):** **Aprobado sin recortes.** Los 264 MB en disco y 405.2 MB RSS pico dejan ~436 MB de margen en disco y ~245 MB de margen en RAM respecto al presupuesto de ADR 0020 §2.12.
- **iOS nativo (nativo + DLC):** Mismo presupuesto de artefactos (202 MB instalados) y carga perezosa + `unload()` en background para evitar jetsam.
- **PWA (Safari / Chrome):** **No descarga ni carga DLC** (`PlatformCapabilities.web.dlc == false`). La PWA no compite por RAM de modelos locales ni almacenamiento de artefactos ONNX.

## 3. Decisión: paquete único vs packs por especialidad

- **Recomendación:** **Paquete único base** para v0.1.x–v1.0.
  - Con `167 MB` comprimidos (`202 MB` instalados), el paquete único incluye el modelo `multilingual-e5-small` INT8, CIE-10 completo y el corpus RAG ligero con un 44% de holgura bajo el límite de 300 MB.
  - Simplifica manifiesto, firma Ed25519, verificación SHA-256 y UX de descarga en un solo botón.
- **Plan de evolución / recorte futuro (si el corpus creciera > 200 MB comprimidos):**
  1. Mantener el paquete base único (modelo + CIE-10 + medicina general/urgencias) y separar packs descargables por especialidad (p. ej. cardiología, pediatría, gineco-obstetricia).
  2. Evaluar reducción a 256 dims o cuantización INT8 de vectores en SQLite si `rag_ligero.db` supera 250 MB.
  3. Sustituir `tokenizer.json` (17 MB) por `sentencepiece.bpe.model` (4.9 MB) ahorrando ~12 MB adicionales si fuera necesario.

## 4. Confirmación de umbrales congelados (ADR 0020 §2.12)

Se **confirman** todos los umbrales del presupuesto provisional sin necesidad de recorte de modelo ni de dimensiones:
- APK base ≤ 80 MB (`62 MB` actual)
- DLC ≤ 300 MB comprimido / ≤ 600 MB instalado (`167 MB` / `202 MB` actual)
- RAM pico ≤ 650 MB PSS (`405.2 MB` medido)
- Cold start ≤ 3 s (`2.11 s` medido), consulta p95 ≤ 300 ms (`299.9 ms` medido), mapeo nota típica ≤ 800 ms.
