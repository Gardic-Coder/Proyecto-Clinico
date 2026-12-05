# Endurecimiento del servicio de IA interno (SEC-07 / #128)

Este documento describe las garantías del servicio Python de IA (`services/ai`)
cuando se activa con `SERVER_AI_ENABLED=true` (`make up-ocr`, `make up-asr` o
`make up-ai`). Complementa el [ADR 0008](adr/0008-recorte-backend-mvp.md) y el
[ADR 0003](adr/0003-anonimizacion-tres-puertas.md).

## 1. Token interno

- `AI_TOKEN` es **obligatorio** y debe tener **al menos 32 bytes aleatorios**.
  Generación: `openssl rand -hex 32` (64 caracteres hex).
- El servicio **no arranca** si el token está vacío, mide menos de 32 bytes o es
  un valor conocido (`dev-internal-token`, `change-me`, `test-internal-token`,
  etc.).
- Las peticiones se autentican con `X-Internal-Token`; la comparación usa
  `secrets.compare_digest` y es fail-closed si el token configurado falta.
- **Rotación:** generar un token nuevo, actualizarlo en el `.env` de la API y de
  los servicios de IA, y reiniciar ambos. Un token viejo deja de funcionar de
  inmediato.
- `make dev` genera y rellena `AI_TOKEN` automáticamente (y regenera tokens
  antiguos o demasiado cortos en `.env`).

## 2. Red y exposición

```
cloudflared ──> api ──> ai-ocr / ai-asr
                 │            ▲
                 └── worker ──┘
     red internal          red ai (internal: true)
```

- `ai-ocr` y `ai-asr` viven **solo** en la red Docker `ai`, declarada
  `internal: true`: sin egress y sin acceso desde `cloudflared`, `postgres` o
  `minio`.
- `api` y `worker` se conectan a `internal` (Postgres, Redis, MinIO,
  cloudflared) y a `ai` (servicios de IA).
- **No se publican puertos** en operación normal. Para benchmarks locales se
  usa el override `infra/compose/compose.bench.yaml`, que publica `8001/8002`
  únicamente en `127.0.0.1`:

  ```bash
  docker compose -f infra/compose/compose.yaml -f infra/compose/compose.bench.yaml \
    --profile all up -d
  ```

- **TLS/mTLS:** no se implementa mientras el servicio viva en la misma red
  interna del host y solo lo alcance la API. La autenticación es bearer token +
  aislamiento de red. Si el servicio se mueve a otro host o red, hay que añadir
  TLS/mTLS antes de exponerlo.

## 3. Uploads y memoria

- Límite por archivo: `MAX_UPLOAD_MB` (50 MB por defecto), compartido por API y
  servicio de IA.
- Para `/v1/ocr` y `/v1/asr` se exige `Content-Length` (411 si falta) y se
  rechaza antes de parsear el multipart si supera `MAX_UPLOAD_MB + 1 MiB` (413).
  Esto evita el bypass con `Transfer-Encoding: chunked`.
- El archivo se vuelca a un temporal `0600` por chunks de 64 KiB con cuota
  acumulada; si se supera, se borra y se responde 413. Nunca se hace
  `await file.read()` completo.
- OCR lee la imagen desde disco (`cv2.imread`) y ASR transcribe el temporal
  directamente; no se duplica el archivo en RAM ni en otro temporal.
- El temporal se elimina siempre en un `finally`.

## 4. Rate limiting

- Middleware en memoria con ventana fija de 60 s:
  - `AI_RATE_LIMIT_RPM` (default 120) por token (hash SHA-256, nunca el token).
  - `AI_RATE_LIMIT_IP_RPM` (default 120) por IP de origen.
- Respuesta `429` con `Retry-After`.
- El servicio corre con `uvicorn --workers 1`; el limitador es global al
  proceso. Si se escala horizontalmente, mover el estado a Redis.

## 5. Debug y health

- `debug=true` en `/v1/deid/scan` devuelve spans con valores originales; solo se
  permite con `MEDNEXO_ENV=dev`. En `staging`/`production` responde `403`.
- `/healthz` y `/readyz` devuelven únicamente `{"status":"ok"}`. No exponen rol,
  modelos cargados ni rutas internas.
- `/metrics` sigue disponible en la red interna para Prometheus.

## 6. Verificación

```bash
cd services/ai && .venv/bin/python -m pytest -q && ruff check app tests
make check
```

Prueba de aislamiento con el stack `all`:

```bash
# Debe funcionar: api y worker comparten la red ai
docker compose exec api wget -qO- http://ai-ocr:8000/healthz

# No debe resolver: cloudflared no está en la red ai
docker compose exec cloudflared wget -qO- http://ai-ocr:8000/healthz
```

## 7. Dependencias y modelos verificados (#130)

- `services/ai/requirements.lock` y `requirements-dev.lock` fijan todas las
  dependencias Python con hashes. La imagen y CI instalan con
  `pip install --require-hashes --no-deps`.
- `services/ai/models.lock.json` fija URL/revisión y SHA-256 de:
  - spaCy `es_core_news_md` 3.8.0;
  - Whisper `Systran/faster-whisper-small` en una revisión concreta;
  - ONNX de RapidOCR `PP-OCRv5` (detección, clasificación y reconocimiento latin).
- `python -m app.tools.install_spacy` descarga y verifica la rueda de spaCy.
- `python -m app.core.models check|whisper|rapidocr|spacy-wheel` verifica el
  manifiesto y los archivos instalados.
- `AI_ALLOW_MODEL_DOWNLOAD=true` permite la descarga fijada en desarrollo. En
  staging/producción debe ser `false`: el servicio falla cerrado si el modelo no
  está predescargado y verificado (`make models`).
- Los manifests se actualizan solo junto con el lockfile y se revisan en PR.
