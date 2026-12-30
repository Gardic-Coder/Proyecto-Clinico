# Pipeline Server-AI de Media para PWA (ASR MP4/AAC + WebM/Opus, OCR) (#255)

## 1. Formatos y validación por magic bytes (`uploads.Detect`)
- **Audio (ASR):** WAV, MP3, M4A, MP4 (`ftypmp42`/`isom`, Safari iOS), OGG/OGA/Opus, WebM (`\x1aE\xdf\xa3`, Chrome), FLAC, AAC (máx. 25 MiB / 900 s).
- **Imágenes (OCR):** JPEG, PNG, WebP, BMP, TIFF (máx. 15 MiB).
- Archivos corruptos o cuya extensión no coincide con los magic bytes son rechazados inmediatamente con `400 unsupported_or_corrupt_media`.

## 2. Transcodificación, resultados efímeros y cero persistencia
- `media.FFmpegTranscoder` normaliza audio a **WAV 16 kHz mono** en un directorio temporal `0700` eliminado inmediatamente vía `defer os.RemoveAll`. Si `ffmpeg` no está presente, devuelve `503 ffmpeg_unavailable` controlado.
- Los resultados (`POST /v1/ai/media/asr`, `POST /v1/ai/media/ocr`) se guardan **exclusivamente en RAM** con TTL de 5 minutos (`EphemeralStore`) y se eliminan atómicamente en el primer `GET /v1/ai/media/jobs/{id}` (cero S3/MinIO, cero mapping persistente, `Cache-Control: no-store`).
- Todas las llamadas exigen `consent_server_ai=true`, consumen cuotas de `#231` (`asr_seconds` / `ocr_pages`) y registran métricas PII-free en `#232`.

## 3. Objetivos de rendimiento (p95)
| Operación | Objetivo p95 |
|---|---|
| Transcodificación + ASR corto (15–30 s) | <= 4 000 ms |
| OCR página única (A4 / foto clínica) | <= 2 500 ms |
| Recuperación + purga efímera `GET /v1/ai/media/jobs/{id}` | <= 50 ms |
