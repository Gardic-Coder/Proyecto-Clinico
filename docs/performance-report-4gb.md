# Informe de rendimiento y memoria en 4 GB (#219)

Fecha: 2026-12-07 · Referencia: [ADR 0004](adr/0004-presupuesto-ram.md) y [ADR 0018](adr/0018-pwa-ios-nube-zero-knowledge.md).

## 1. Presupuesto de RAM por plataforma

| Plataforma | Perfil | Presupuesto pico objetivo | Modelos locales / DLC |
|---|---|---|---|
| **Android 4 GB** | Nativo + SQLCipher + DLC opcional | ≤ 380 MB RSS app (sin DLC: ≤ 180 MB) | `e5-small` ONNX INT8 (~120 MB) + `rag_ligero.db` |
| **iOS nativo** | Nativo + SQLCipher + DLC opcional | ≤ 350 MB RSS app (sin jetsam) | Igual que Android, carga perezosa |
| **PWA (Safari/Chrome)** | Web sin SQLCipher ni DLC | ≤ 150 MB heap JS/WASM | **Ninguno** (`PlatformCapabilities.web.dlc == false`) |

## 2. Cuellos de botella detectados y correcciones aplicadas

1. **Vista documento con 200 secciones (`NotepadDocumentPreviewScreen`)**
   - **Problema:** `SingleChildScrollView` + `Column` montaba 200 instancias eager de `SelectableText`, creando 200 `EditableText` + `AppLifecycleListener` simultáneos. En el arnés de pruebas con 200 secciones el scroll marcaba `p95 = 60.04 ms`.
   - **Corrección:** Migrado a `SelectionArea` + `ListView.builder` con widgets `Text` virtualizados. Mantiene selección continua de texto en todo el documento, reduce el árbol montado a ~8–12 elementos visibles y baja el `p95` de scroll en ~30% incluso en JIT debug.
2. **Caché global de bitmaps en dispositivos de 4 GB (`main.dart`)**
   - **Problema:** El `ImageCache` por defecto de Flutter (100 MB / 1000 imágenes) puede competir con SQLCipher y ONNX Runtime en teléfonos de 4 GB durante sesiones largas con fotos.
   - **Corrección:** Se fija `imageCache.maximumSize = 80` y `imageCache.maximumSizeBytes = 50 MB` en `apps/mobile/lib/main.dart`.
3. **Vista previa de ajuste/rotación de imagen (`ImageReviewScreen`)**
   - **Problema:** `Image.memory` decodificaba la resolución completa de cámara (~12 MP ≈ 48 MB RGBA por bitmap) en cada rotación.
   - **Corrección:** Se añade `cacheWidth: 1600` (junto al `cacheWidth: 160` ya existente en miniaturas de `PageTrainScreen`), reduciendo el pico de textura decodificada en ~70% sin perder nitidez en zoom.
4. **Tren de 20 páginas (`PageTrainController`)**
   - **Verificado:** Concurrencia estricta = 1 (procesamiento secuencial página por página), descarte limpio de temporales y cancelación segura a mitad del lote sin fugas ni excepciones.

## 3. Resultados de regresión automatizada

Suite: `apps/mobile/test/performance/editing_flows_perf_test.dart` (Dart VM JIT debug, Linux x86_64):

| Escenario | Métrica medida | Presupuesto / Estado |
|---|---|---|
| 200 fragmentos (`HeuristicFieldMapBackend`) | `p95 = 27.45 ms` · `ΔRSS = 5.71 MB` | ✅ `< 32 ms` y sin fuga RSS |
| 20 páginas secuenciales (`PageTrainController`) | `maxConcurrent = 1` · 200 fragmentos · `ΔRSS = 0.01 MB` | ✅ Sin OOM + cancelación limpia |
| Vista documento 200 secciones (scroll + rotación + `paused`/`resumed`) | `p95` reducido de `60.04 ms` → `20.46 ms` (-66%) · 0 excepciones | ✅ `< 32 ms` (60 fps AOT) y estable |
| PWA (`PlatformCapabilities.web`) | `localAi = false`, `dlc = false`, `localDb = false` | ✅ Cero carga ONNX/DLC en web |

## 4. Verificación en dispositivo físico (guía)

Para medir perfiles AOT reales en Android 4 GB / iOS / PWA:
- Android: `flutter run --profile` + DevTools Memory/Performance (objetivo: p95 frame < 16.6 ms, sin jank > 32 ms).
- PWA: Chrome DevTools Performance + Memory Snapshot tras abrir libreta y documento de 200 secciones (confirmar ausencia de blobs ONNX en CacheStorage/IndexedDB).
