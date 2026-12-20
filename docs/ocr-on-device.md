# OCR on-device (`ML Kit`) — contrato para recuadros y multipágina

> Implementa el alcance ampliado de [#27](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/27) sobre el spike [#9](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/9) y el [ADR 0010](adr/0010-ocr-on-device-y-mapeo-heuristico.md).

## 1. Pipeline

`LocalOcrService` (`apps/mobile/lib/ai/local_ocr_service.dart`) ejecuta:

1. Preprocesado opcional en Dart (`bakeOrientation`, redimensionado a `maxDimensionPx`, contraste).
2. `ML Kit Text Recognition` (script Latin) 100 % offline.
3. Reconstrucción espacial de filas por `centerY`/`left`.
4. Normalización de `boundingBox` a 0..1 y asignación de página.

Los temporales de preprocesado se eliminan en `finally`, incluso si ML Kit falla.

## 2. Contrato de salida

`LocalOcrResult` expone:

| Campo | Tipo | Descripción |
|---|---|---|
| `page` | `int` | Índice 0-based dentro del tren de fotos. |
| `pageNumber` | `int` | Página 1-based para UI. |
| `blocks` | `List<LocalOcrBlock>` | Bloques con `bbox` normalizado y `page`. |
| `lines` | `List<LocalOcrLine>` | Todas las líneas en orden de lectura. |
| `text` | `String` | Texto reconstruido por filas. |
| `imageWidth`/`imageHeight` | `int` | Dimensiones de la imagen ya procesada. |
| `preprocessMs`/`ocrMs`/`totalMs` | `int` | Telemetría local sin PII. |

Cada `LocalOcrLine`/`LocalOcrBlock` conserva las coordenadas en píxeles (`left`,
`top`, `right`, `bottom`) y añade:

- `bbox`: `NormalizedBBox(x, y, w, h)` con `0 <= x`, `0 <= y`,
  `w > 0`, `h > 0`, `x + w <= 1`, `y + h <= 1`.
- `page`: índice 0-based.

La normalización recorta al rango 0..1 y devuelve `null` si la caja no tiene
área o la imagen no se pudo decodificar; nunca se inventan coordenadas.

## 3. Texto y recuadros

- `toJson()`/`toJsonString()` devuelven un contrato estable sin rutas, bytes ni
  PII de la imagen:

```json
{
  "page": 0,
  "page_number": 1,
  "engine": "mlkit_latin_v2",
  "image_width": 2048,
  "image_height": 1536,
  "lines": [
    {"text": "Hemoglobina", "page": 0, "bbox": {"x": 0.05, "y": 0.1, "w": 0.2, "h": 0.03}, "confidence": 0.91}
  ]
}
```

El editor visual de recuadros (#202) y el flujo de fragmentos (#204) consumen
ese JSON o las clases directamente: `NoteFragment` ya acepta `bbox` normalizado
y `page`.

## 4. Tren multipágina

```dart
final pages = await service.recognizePages(
  files,
  config: const LocalOcrConfig(maxDimensionPx: 2048),
  onProgress: (done, total) => debugPrint('$done/$total'),
);
```

- Índices consecutivos desde `firstPage` (0 por defecto).
- Procesamiento **secuencial**: nunca se decodifican dos páginas a la vez, para
  acotar el pico de RAM en equipos de 4 GB.
- Límite por defecto de 50 páginas (`maxPages`); tren vacío devuelve `[]`.
- Cada página borra su temporal antes de empezar la siguiente.

## 5. Rendimiento y memoria

- Se reutiliza un único `TextRecognizer` durante la sesión; `dispose()` al
  salir de captura.
- Solo se re-codifica la imagen cuando hay rotación, recorte o filtro. Una
  imagen ya orientada y `<= 2048 px` se pasa a ML Kit sin recomprimir.
- Los filtros opcionales deben ejecutarse en isolate (`compute`/`Isolate.run`).
- Objetivo: < 850 ms por página en gama media (medido en el spike: p50 363 ms
  OCR, p90 511 ms; primer frame en frío ~935 ms).

## 6. Plataformas

| Plataforma | Backend |
|---|---|
| Android | ML Kit Text Recognition (Latin, offline). |
| iOS | ML Kit/ Vision según compatibilidad de plugins; validar en #257. |
| PWA/Web | OCR server-side (#255). **No se incluye ML Kit en el grafo web.** |

## 7. Tren multipágina en la captura (#211)

La pestaña de imagen incluye **Tren multipágina** (`PageTrainScreen`), que
consolida hasta 10 fotos de una misma historia:

- Añadir páginas desde cámara, galería múltiple o escáner de documentos.
- Reordenar con arrastre, quitar páginas y reintentar solo las fallidas.
- Procesar en orden con `LocalPageOcrRunner`: una página a la vez, sin
  `Future.wait`, para no multiplicar el pico de RAM.
- Progreso por página y cancelación. Al cancelar se descarta la inferencia en
  curso, las páginas vuelven a `pendiente` y **no se consolida un resultado
  parcial**.
- Cada página conserva su índice, bbox normalizado y confianza. El resultado se
  consolida con `PageTrainResult.text` y puede convertirse en fragmentos de
  libreta con `toNoteFragments(noteId: ...)` (#204).
- Las copias temporales propias se borran al quitar la página, descartar el tren
  o cerrar la pantalla; las imágenes originales de la galería no se tocan.
- Un fallo de OCR deja la página reintentable; las demás siguen procesándose.

La UI y el runner concreto son nativos. El controlador y los modelos no
importan `dart:io`: la PWA podrá inyectar un `PageOcrRunner` que envíe cada
página al pipeline server-AI (#255) sin cambiar orden, reintento ni
consolidación.

## 8. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/ai/local_ocr_service_test.dart
flutter test test/features/capture/page_train_controller_test.dart
```

Los tests cubren normalización y recorte 0..1, páginas, orden secuencial de 10
páginas, rechazo de trenes enormes, JSON sin rutas y borrado de temporales.
El tren multipágina añade pruebas de orden, reintento por página, cancelación
sin resultado parcial, reindexado y borrado de copias propias.
La validación de latencia/RAM en hardware de 4 GB queda como medición de
dispositivo en #27/#43.
