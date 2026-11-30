# MedNexo (nombre de trabajo)

Pipeline de captura clínica: imagen → texto, audio → texto, con anonimización medible.
Fase 1: validar autenticación, flujo asíncrono y **calidad real de los modelos** antes de
construir calculadoras o historias clínicas.

## Arquitectura

```
Flutter ──HTTP──> Go API (auth, jobs, almacenamiento) ──red interna──> Python (OCR / ASR / DeID)
                        │                                              ai-ocr   ai-asr
                        ├── Postgres (usuarios, jobs, auditoría)
                        ├── Redis (cola asynq)
                        └── MinIO (artefactos con TTL)
```

- La IA es **stateless** y no toca la base de datos clínica.
- Go orquesta; Python solo calcula. Se puede mover el servicio de IA a otro host cambiando una URL.
- Ningún artefacto (imagen/audio) se conserva más de 1 h, y se borra al terminar el job.

## Requisitos

- Docker + Compose v2
- Go 1.27.4 (`go1.27.4`)
- Python 3.13 para el servicio de IA (no 3.14: PaddlePaddle aún no publica ruedas `cp314`)
- Flutter 3.44+

## Arranque

```bash
cp .env.example .env   # sustituye contraseñas, JWT_SECRET, MAPPING_KEY y AI_TOKEN por secretos aleatorios
make models            # descarga Whisper small (~480 MB) al volumen (si usas ASR en servidor)
make up                # stack completo (OCR RapidOCR PP-OCRv5 + ASR Whisper)
make up-ocr            # solo OCR (sin ai-asr; libera ~1.5 GB RAM para usar ASR local en el teléfono)
make up-asr            # solo ASR + DeID (sin ai-ocr)
make up-core           # solo API + Worker + Postgres + Redis + MinIO (sin IAs en servidor)
make ps
curl -s localhost:8080/healthz
scripts/e2e.sh         # registro -> OCR/ASR -> anonimización -> borrado
```

Puertos publicados en el anfitrión:

| Puerto | Bind | Servicio | Nota |
|---|---|---|---|
| 8080 | `0.0.0.0` | API | único servicio expuesto a la LAN (para dispositivos físicos); abre `8080/tcp` si usas firewall |
| 5433 | `127.0.0.1` | Postgres | 5432 suele estar ocupado por un Postgres local |
| 9001 | `127.0.0.1` | MinIO (consola) | la API S3 queda en la red interna |
| 8001 / 8002 | `127.0.0.1` | ai-ocr / ai-asr | **solo para benchmarks**; exigen `X-Internal-Token` |

Presupuesto de RAM: **4 GB** repartidos (api 256m, worker 320m, ai-ocr 1g, ai-asr 1.5g,
postgres 384m, redis 128m, minio 192m). El swap del host no cuenta para ese límite.

## App móvil

```bash
cd apps/mobile
# Dispositivo físico en la misma red Wi-Fi (también editable dentro de la app):
flutter build apk --release --dart-define=API_BASE_URL=http://<IP-de-tu-PC>:8080
# O en desarrollo directo:
flutter run --dart-define=API_BASE_URL=http://<IP-de-tu-PC>:8080
```

La app permite configurar la URL del servidor desde la pantalla de inicio de sesión,
tomar fotos con la cámara o elegir de galería, grabar audio o subir un archivo de audio,
esperar el job asíncrono y mostrar el texto **anonimizado** junto con el conteo de entidades.
El interruptor «Mostrar datos originales» reconstruye tanto el texto como los segmentos con el
mapeo reversible, que solo existe durante una hora después de procesado el trabajo.

## API

| Método | Ruta | Descripción |
|---|---|---|
| POST | `/v1/auth/register` | registro email+password |
| POST | `/v1/auth/login` | access (15 min) + refresh (30 d) |
| POST | `/v1/auth/refresh` | rotación de refresh |
| POST | `/v1/auth/logout` | revoca refresh |
| GET | `/v1/me` | perfil |
| POST | `/v1/jobs` | multipart `kind=ocr\|asr` + `file` |
| GET | `/v1/jobs/{id}` | estado y resultado redactado |
| DELETE | `/v1/jobs/{id}` | borra job y artefacto |

## Calidad de modelos

```bash
make bench-dataset   # fixtures sintéticos: 40 imágenes, 260 textos, 6 audios
make bench-ocr       # CER, términos clínicos, latencia
make bench-audio     # WER, RTF
make bench-deid      # fugas y recall en el corpus sintético
make bench-deid-hard # fugas en la suite adversarial held-out
```

Los resultados quedan en `bench/results/` y el informe con las cifras medidas está en
`docs/bench-fase1.md`. Criterio de aceptación de anonimización: **0 fugas** y recall ≥ 0.98
en identificadores directos, tanto en el corpus sintético como en la suite adversarial.

## Documentación

- `docs/adr/0001-monorepo.md`
- `docs/adr/0002-ai-stateless.md`
- `docs/adr/0003-anonimizacion-tres-puertas.md`
- `docs/adr/0004-presupuesto-ram.md`
- `docs/bench-fase1.md`
