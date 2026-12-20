# Orquestador de ingesta multi-fuente (#213)

> Implementación: [`apps/mobile/lib/ai/ingestion/`](../apps/mobile/lib/ai/ingestion/).
> Tests: [`apps/mobile/test/ai/ingestion_orchestrator_test.dart`](../apps/mobile/test/ai/ingestion_orchestrator_test.dart).

## 1. Objetivo

Un único pipeline para foto, tren de fotos, dictado y documentos:

```text
fuente → extractor → ExtractedSource → NoteFragment[] → PII egress → mapeo
```

Todos los extractores devuelven el mismo contrato de bloques y terminan en
`NoteFragment` con página, bbox, confianza, procedencia y orden.

## 2. Piezas

| Pieza | Responsabilidad |
|---|---|
| `IngestionSource` | `camera`, `pageTrain`, `dictation`, `document`, `manual`. |
| `IngestionExtractor` | Contrato de extracción por fuente. |
| `OcrIngestionExtractor` | OCR local o servidor inyectado (cámara y tren). |
| `AsrIngestionExtractor` | ASR local o servidor inyectado (dictado/audio). |
| `DocumentIngestionExtractor` | `.docx`/`.pdf` vía el importador de #212. |
| `ManualIngestionExtractor` | Texto manual y dictado nativo del teclado. |
| `IngestionOrchestrator` | Progreso, reintentos, cancelación, normalización, PII y mapeo. |
| `IngestionPolicy` | Selección local/servidor por plataforma. |
| `IngestionResult` | Fragmentos locales + egress redactado + `fieldMap`. |

## 3. Selección por capacidad

`IngestionPolicy.forPlatform(isWeb: true)` deja `allowLocalMedia = false` y
`allowServerMedia = true`: la PWA nunca intenta cargar OCR/ASR locales. En
Android/iOS se prefiere el extractor local.

Orden de preferencia:

1. OCR/ASR/documento local.
2. OCR/ASR/documento servidor.
3. Manual.

Si se selecciona un backend de servidor, se exige:

- `consentToServerMedia: true`;
- `serverTtl` explícito.

Sin ambos, la ingesta falla antes de enviar nada (`consent_required` /
`ttl_required`).

## 4. PII y egress

- El filtro PII (#210) se ejecuta **una sola vez**, al final, sobre el texto
  concatenado de los fragmentos.
- `IngestionResult.fragments` conserva el texto clínico local para la libreta.
- `IngestionResult.egress` contiene el texto redactado y el mapping en RAM. Es
  lo único que puede enviarse a RAG o a un backend remoto.
- Si el filtro falla, la ingesta termina en `failed` con `pii_failed`, sin
  egress ni fragmentos (fail-closed).
- La telemetría solo incluye fuente, backend, estado, contadores, intentos y
  duración; nunca texto, tokens ni valores.

## 5. Progreso, cancelación y reintentos

- `onProgress` emite `extracting`, `normalizing`, `filtering`, `mapping` y
  `done`.
- La cancelación devuelve `IngestionStatus.cancelled` sin fragmentos parciales.
- Los reintentos internos solo ocurren si el error es `retryable`.
- Los IDs de fragmento son deterministas:
  `'{jobId}-frag-0000'`, `'{jobId}-frag-0001'`, …
  Reintentar con el mismo `jobId` reemplaza los mismos fragmentos y no duplica.

## 6. Integración con mapeo

Si la solicitud incluye una `TemplateVersion`, el orquestador ejecuta
`HeuristicFieldMapBackend` (#29) sobre los fragmentos y devuelve `fieldMap` con
sugerencias, confianza y `needsReview`.

## 7. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/ai/ingestion_orchestrator_test.dart
flutter test
flutter build web --release
```

Cubre:

- misma forma de fragmentos para cámara, tren, dictado, documento y manual;
- PII aplicada una sola vez y egress sin identificadores;
- cancelar sin fragmentos y reintento con IDs estables;
- fallo transitorio recuperado sin duplicar;
- PWA sin OCR local, con consentimiento y TTL obligatorios;
- mapeo heurístico integrado;
- fail-closed del filtro PII;
- progreso por etapas y telemetría PII-free.

## 8. Límites

- Los extractores OCR/ASR reales se inyectan desde la capa nativa/servidor; este
  módulo no importa ML Kit ni `dart:io`.
- El OCR de PDF escaneado en PWA sigue pendiente de #255.
- La segunda puerta real del servidor (#229/#230) revalidará el egress.
