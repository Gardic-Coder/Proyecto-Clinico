# ADR 0004 — Presupuesto de RAM y modelos por defecto

> **Estado en MVP:** En pausa para despliegue MVP (servicios `ai-ocr`, `ai-asr`, `redis` y `minio` dormidos según [ADR 0005](0005-local-first-cifrado.md)). Sigue vigente como referencia cuando se levante el stack de IA en servidor.

## Decisión

Límite duro de **4 GB** para contenedores (`mem_limit` = `memswap_limit`, sin swap interno):

| Servicio | Límite |
|---|---|
| api | 256 MB |
| worker | 320 MB |
| ai-ocr | 1 024 MB |
| ai-asr | 1 536 MB |
| postgres | 384 MB |
| redis | 128 MB |
| minio | 192 MB |
| **Total** | **3 840 MB** |

Modelo ASR por defecto: `faster-whisper small` int8 (~0.6 GB en uso).
`large-v3-turbo` int8 cabe en 1.5 GB solo con `beam_size=1` y concurrencia 1; si el
benchmark lo requiere, se levanta con un override temporal y se documenta el pico real.

## Motivos

- El host tiene 7.6 GB y comparte memoria con el escritorio.
- La concurrencia, no el modelo, es la causa principal de OOM: la cola `asr` corre con
  concurrencia 1 y `ocr` con 2.
- `memswap_limit = mem_limit` evita que un pico de ASR degrade todo el host por swapping.

## Consecuencias

- `WHISPER_MODEL` es configurable; subir a `turbo` exige subir `ai-asr` a ~2.5 GB.
- El benchmark debe reportar RSS pico para justificar cada cambio de modelo.
