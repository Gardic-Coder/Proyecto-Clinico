# MedNexo *(nombre provisional)*

**MedNexo** es una aplicación diseñada para médicos, estudiantes de medicina y profesionales de carreras afines que busca facilitar la transcripción de evoluciones, notas médicas, ingresos e informes clínicos. Combina modelos de **inteligencia artificial local (on-device)** y **en servidor** para convertir rápidamente voz e imágenes en texto y, progresivamente, volcar la información en plantillas y formatos clínicos registrados.

La arquitectura sigue un enfoque **local-first** orientado a la privacidad: **el servidor no almacena ningún dato personal identificable (PII)** de los pacientes. Las historias, evoluciones y notas médicas están pensadas para residir principalmente en el dispositivo del profesional, utilizando una capa de anonimización (DeID) verificable antes de cualquier procesamiento o persistencia remota.

> **Aviso importante:** MedNexo **no reemplaza ni busca sustituir el criterio médico**. Es una herramienta de apoyo y asistencia para agilizar tareas administrativas y repetitivas de documentación clínica.

---

## Estado Actual del Proyecto

El proyecto se encuentra en **Fase 2 (pruebas funcionales en dispositivo Android físico)**. Actualmente la aplicación cubre únicamente el flujo de **autenticación, captura y transcripción (voz e imagen) + validación de anonimización**.

### Lo que ya funciona
- **Autenticación básica completa**: registro, inicio de sesión, JWT de acceso (15 min) con rotación persistente de refresh token (30 días), cierre de sesión y `/v1/me`.
- **Audio → Texto (híbrido: Local y Servidor)**:
  - **En el teléfono (on-device):** Whisper cuantizado (`sherpa_onnx` sobre `arm64-v8a`) con descarga bajo demanda de `Whisper Base (int8, ~62 MB)` o `Whisper Small (int8, ~250 MB)`, troceado automático para audios largos (> 30 s) y **decodificador nativo Android** (`MediaExtractor` + `MediaCodec`) para transcribir tanto grabaciones en vivo como archivos existentes (`.mp3`, `.m4a`, `.ogg`, `.opus`, `.aac`, `.flac`, `.wav`).
  - **En el servidor:** `faster-whisper` (`small`, int8 en CPU).
  - Interruptor en tiempo real dentro de **Ajustes de IA** para alternar entre modo local y modo servidor.
- **Imagen → Texto (OCR)**:
  - **En el servidor:** **RapidOCR (`PP-OCRv5` Latin/Español sobre ONNX Runtime)** como motor principal (pre-empaquetado offline en Docker) y **Tesseract** (con preprocesado suave CLAHE) como motor alternativo seleccionable para comparar resultados.
  - **En la app móvil:** escáner de documentos nativo (`google_mlkit_document_scanner` con recorte de 4 bordes y corrección de perspectiva), captura desde cámara/galería y pantalla previa de revisión con zoom, rotación 90° y filtros interactivos (**Original**, **Alto contraste**, **Documento B&N**, **Nitidez**).
- **Anonimización verificable (DeID)**:
  - En el teléfono se muestra el texto íntegro por defecto con un interruptor **«Vista anonimizada (validar DeID)»** para comprobar en vivo qué entidades sensibles se ocultarían antes de enviar al servidor.
  - Normalizador de números hablados en español (`spoken_numbers.py` en servidor y `local_deid.dart` en cliente) capaz de detectar cédulas y teléfonos dictados dígito a dígito, en pares, en tríos o en cifra completa (millones/miles/centenas), además de nombres (`Paciente:`, `Dr.`, `me llamo`, `mi nombre es`, `yo soy`), correos, RIF y direcciones.
  - Endpoint `POST /v1/deid/scan` para validar texto transcrito localmente contra el motor completo (`regex + spaCy`) sin almacenarlo en el servidor.
- **Servidor modular por perfiles Docker**:
  - Permite levantar ambas IAs (`make up`), solo OCR liberando ~1.5 GB de RAM (`make up-ocr`), solo ASR (`make up-asr`) o solo los servicios base sin IA (`make up-core`).
  - Endpoint `GET /v1/capabilities` para que la app muestre qué módulos remotos están encendidos.

### Lo que aún está en ajuste / limitaciones conocidas
- **Calibración de DeID en escenarios reales:** aunque la suite sintética y adversarial (`deid_hard`) mantiene **0 fugas**, el texto real proveniente de fotos OCR ruidosas o habla muy coloquial aún puede producir falsos positivos/negativos puntuales que se siguen refinando iterativamente.
- **Velocidad de Whisper Small on-device:** es usable y preciso en teléfonos de 8 GB de RAM, pero más lento que en servidor; se evalúan optimizaciones futuras para equipos de 4 GB de RAM.
- **Persistencia local-first cifrada (base en `#15`):** la base de datos clínica local (`Drift` + `SQLite3MultipleCiphers` en SQLCipher v4, DEK de 256 bits y tokens de sesión en Android Keystore, exclusión de backups del SO y migraciones versionadas) ya está implementada en `apps/mobile/lib/storage/`; el CRUD visual de notas, listado y detalle se construyen en `#16`.
- **Endurecimiento de producción:** TLS/HTTPS, firma release obligatoria con verificación de certificado y auditoría de retención.

---

## Roadmap (Etapas Previstas)

| Fase | Alcance | Estado |
|---|---|---|
| **Fase 1** | Arquitectura monorepo, autenticación, cola asíncrona, privacidad en 3 puertas y benchmarks base (DeID, OCR, ASR). | Completada |
| **Fase 2** | Whisper on-device en APK, decodificador nativo WAV, RapidOCR `PP-OCRv5` + escáner/filtros en app, DeID para voz dictada, perfiles modulares Docker y CI/CD con versionado automático. | **Actual (en pruebas)** |
| **Fase 3** | Persistencia local-first (historias y notas médicas en el dispositivo), **plantillas SOAP** y formatos clínicos editables, y **calculadoras médicas** de utilidad rápida. | Próxima |
| **Fase 4** | Módulo de análisis de **ECGs y monitores de signos vitales** para asistir en la detección de anomalías y patologías visibles. | Planificada |
| **Fase 5** | Módulo de **imagenología médica** (soporte para estudios como Rayos X, tomografías y otros formatos de imagen diagnóstica). | Planificada |
| **Fase 6** | **RAG clínico** conectado a fuentes médicas verificadas para dotar a los agentes de IA de contexto clínico preciso y trazable. | Planificada |

---

## Arquitectura

```text
Teléfono Android (Flutter, local-first)
  ├── Whisper ONNX int8 (ASR local opcional) + Decodificador nativo WAV 16 kHz
  ├── Escáner de documentos (ML Kit) + Filtros de contraste (Isolate)
  ├── Validador DeID local (números hablados + regex)
  └── HTTP :8080 ──> Go API (auth, capabilities, jobs, proxy DeID)
                        ├── Postgres 18 (usuarios, jobs sin PII, auditoría)
                        ├── Redis 8 (cola asynq)
                        ├── MinIO (artefactos temporales con TTL ≤ 1 h, borrados al terminar)
                        └── Red interna ──> Python FastAPI (stateless)
                                              ├── ai-ocr (perfil: ocr | all) -> RapidOCR PP-OCRv5 / Tesseract + DeID
                                              └── ai-asr (perfil: asr | all) -> faster-whisper small int8 + DeID
```

- La IA en servidor es **stateless** y nunca accede a la base de datos clínica.
- Go orquesta; Python solo ejecuta inferencia. Cada módulo de IA puede activarse o desactivarse independientemente.
- Ningún artefacto (imagen/audio) permanece en MinIO más de 1 hora y se elimina al finalizar el job.

---

## Requisitos

- Docker + Compose v2
- Go `1.27.4` (o compilación vía Docker)
- Python `3.13` para el servicio de IA (dentro de Docker)
- Flutter `3.44+` (y Android SDK si compilas localmente; recomendado usar GitHub Actions en equipos de 8 GB RAM)

---

## Arranque del Servidor

```bash
# Arranque rápido en 1 comando (crea .env, levanta MVP API+Postgres, espera /readyz y siembra usuarios dev):
make dev

# Verificar lint, tests y compose en local:
make check

# Modos manuales:
make up                # solo API + Postgres (requiere .env con secretos; usa make dev la primera vez)
make seed              # siembra idempotente de usuarios dev + smoke check MVP

# Modos con IA en servidor (dormidos en MVP; requieren SERVER_AI_ENABLED=true, ver ADR 0008):
make models            # descarga Whisper small (~480 MB) al volumen infra/models
make up-ai             # stack completo con OCR + ASR en servidor
make up-ocr            # solo OCR + DeID en servidor (sin ai-asr)
make up-asr            # solo ASR + DeID en servidor (sin ai-ocr)

make ps
curl -s http://127.0.0.1:8080/readyz
```

`make dev` genera secretos aleatorios en `.env` la primera vez. `make up` no
los genera: si el `.env` conserva placeholders o valores de ejemplo, la API
falla al arrancar a propósito.

> Usuarios de desarrollo sembrados por `make dev` / `make seed`: `medico@mednexo.local` y `estudiante@mednexo.local` (contraseña `mednexo-dev-1234`). El fixture sintético de plantillas y notas locales para tests/debug vive en [`packages/contracts/fixtures/dev-seed.json`](packages/contracts/fixtures/dev-seed.json) y nunca se envía al servidor ni se incluye en la APK release.

Puertos publicados en el anfitrión:

| Puerto | Bind | Servicio | Nota |
|---|---|---|---|
| `8080` | `0.0.0.0` | API Go | Único servicio expuesto a la LAN para teléfonos físicos; abre `8080/tcp` si usas firewall. |
| `5433` | `127.0.0.1` | Postgres 18 | `5432` suele estar ocupado por un Postgres local. |
| `9001` | `127.0.0.1` | MinIO (consola) | La API S3 (`9000`) queda solo en la red interna. |
| `8001` / `8002` | `127.0.0.1` | `ai-ocr` / `ai-asr` | Solo para benchmarks locales; exigen `X-Internal-Token`. |

---

## Flujo de Trabajo, Ramas y Compilación Automática de APK

El repositorio usa dos ramas de larga vida. La guía completa —ramas, commits, PRs, review, issues y
releases— está en **[`CONTRIBUTING.md`](CONTRIBUTING.md)**. Resumen:

- **`develop`**: integración continua. Todo cambio entra por PR desde una rama `<tipo>/<nº-issue>-<slug>`.
- **`master`**: rama estable. Solo recibe PRs desde `develop`; cada merge dispara el release.
- **CI** ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)): en cada PR corre `go vet`+`go test`,
  `ruff`+`pytest` y `flutter analyze`+`flutter test`, consolidado en el check `ci/required`.
- Antes de mergear: CI verde, una aprobación, CODEOWNERS del carril aprobado y conversaciones
  resueltas (squash merge).
- Los issues usan plantilla (**Funcionalidad**, **Bug**, **Spike**) y labels `lane/*`, `type/*`,
  `size/*`, `priority/*`.

### Versionado y compilación automática (GitHub Actions)
El workflow [`.github/workflows/build-apk.yml`](.github/workflows/build-apk.yml) se dispara **automáticamente cada vez que se acepta (mergea) una Pull Request hacia `master`** (y también admite ejecución manual desde la pestaña *Actions*):

1. Calcula automáticamente la siguiente versión SemVer en `apps/mobile/pubspec.yaml` (`MAJOR.MINOR.PATCH+BUILD_NUMBER`) según las etiquetas de la PR o los commits (Conventional Commits):
   - Label `major` o commit con `BREAKING CHANGE` / `!:` → sube `MAJOR`.
   - Label `minor` o commit `feat:` → sube `MINOR`.
   - Resto (`fix:`, `chore:`, `docs:`, etc.) → sube `PATCH`.
   - Incrementa siempre `+BUILD_NUMBER` (`versionCode` de Android).
2. Ejecuta `flutter analyze` y `flutter test`.
3. Compila el APK release optimizado solo para `android-arm64` (`--split-per-abi`) con la URL fija de producción.
4. Verifica la firma con `apksigner` antes de subir el artifact y de nuevo antes de publicar.
5. Hace commit del nuevo `pubspec.yaml` en `master` (`[skip ci]`), crea el tag `vX.Y.Z`, sube el artifact y publica un **GitHub Release** con el `.apk` adjunto listo para descargar en el teléfono.

> **Requisito de release (#125):** los secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` y `ANDROID_KEY_PASSWORD`, junto con la variable `ANDROID_CERT_SHA256`, son obligatorios. Sin ellos el release falla; ya no existe fallback a la clave debug ni un input para inyectar otra URL de API.

Para compilar localmente con consumo reducido de RAM (deteniendo Docker antes), usa el build **debug** contra el servidor local:
```bash
make down
adb reverse tcp:8080 tcp:8080
cd apps/mobile && flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8080
```
El build `--release` local exige exportar `KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` y `KEY_PASSWORD`; los detalles están en [`apps/mobile/README.md`](apps/mobile/README.md).

---

## API HTTP (v1)

| Método | Ruta | Auth | Descripción |
|---|---|---|---|
| `GET` | `/healthz` | No | Liveness de la API |
| `GET` | `/readyz` | No | Estado de Postgres, MinIO y módulos de IA (`ok` / `disabled` / `down`) |
| `GET` | `/privacy` | No | Política de Privacidad mínima HTML (local-first, cero PII clínica en servidor) |
| `GET` | `/v1/auth/providers` | No | Métodos de acceso activos (`password`, `google`, `password_reset`, `demo_mode`) |
| `POST` | `/v1/auth/register` | No | Registro email + password (mín. 10 caracteres; respeta allowlist si `DEMO_MODE=true`) |
| `POST` | `/v1/auth/login` | No | Emite access token (15 min) + refresh token (30 d) |
| `POST` | `/v1/auth/oauth/google` | No | Verifica `id_token` de Google (JWKS, `iss`/`aud`/`exp`/`iat`, `email_verified`) sin auto-link y emite tokens propios |
| `POST` | `/v1/auth/password-reset/request` | No | Solicita un token temporal de 256 bits por correo (sin enumeración de cuentas; requiere Resend o SMTP activo) |
| `POST` | `/v1/auth/password-reset/confirm` | No | Valida el token de un solo uso (máx. 5 intentos), actualiza contraseña y revoca todos los refresh tokens activos |
| `POST` | `/v1/auth/refresh` | No | Rotación transaccional de refresh token |
| `POST` | `/v1/auth/logout` | No | Revoca refresh token |
| `POST` | `/v1/auth/change-password` | Bearer | Cambia contraseña (`10..128` chars), revoca sesiones previas y emite nuevos tokens (`409` en cuentas OAuth-only) |
| `GET` | `/v1/me` | Bearer | Perfil del usuario autenticado (`id`, `email`, `has_password`, `created_at`) |
| `DELETE` | `/v1/me` | Bearer | Elimina cuenta y datos asociados (`password` si `has_password=true`, o `confirm="DELETE"` + sesión reciente en cuentas OAuth-only) |
| `GET` | `/v1/capabilities` | Bearer | Módulos de IA habilitados y sanos (todos `disabled` en MVP) |
| `POST` | `/v1/telemetry/events` | Bearer | Ingesta de lote (`1..50`) de eventos de actividad del catálogo cerrado sin texto libre ni PII (`202`, fail-closed) |
| `POST` | `/v1/telemetry/errors` | Bearer | Reporte técnico de errores sanitizado sin `exception.message` con scrubber fail-closed (`202`) |
| `POST` | `/v1/deid/scan` | Bearer | *(Dormido en MVP; requiere `SERVER_AI_ENABLED=true`)* Escaneo/anonimización sin persistencia |
| `POST` | `/v1/jobs` | Bearer | *(Dormido en MVP; requiere `SERVER_AI_ENABLED=true`)* Subida multipart `kind=ocr\|asr` |
| `GET` | `/v1/jobs/{id}` | Bearer | *(Dormido en MVP; requiere `SERVER_AI_ENABLED=true`)* Estado y resultado redactado |
| `DELETE` | `/v1/jobs/{id}` | Bearer | *(Dormido en MVP; requiere `SERVER_AI_ENABLED=true`)* Elimina job y artefacto |

---

## Calidad de Modelos y Benchmarks

```bash
make bench-dataset   # fixtures sintéticos: 40 imágenes, 260 textos, 6 audios
make bench-ocr       # CER, términos clínicos, latencia
make bench-audio     # WER, RTF
make bench-deid      # fugas y recall en el corpus sintético
make bench-deid-hard # fugas en la suite adversarial held-out
make bench-mlkit-entity # techo de recall de ML Kit Entity Extraction (#209)
```

Los resultados se almacenan en `bench/results/` y el informe de referencia en `docs/bench-fase1.md`. Criterio de aceptación de anonimización: **0 fugas** y recall ≥ 0.98 en identificadores directos.

## Documentación Técnica

- [`CONTRIBUTING.md`](CONTRIBUTING.md) — Flujo de ramas, commits, PRs, review y releases
- [`apps/mobile/README.md`](apps/mobile/README.md) — Guía de la aplicación móvil Android
- [`docs/adr/0001-monorepo.md`](docs/adr/0001-monorepo.md) — Estructura de monorepo
- [`docs/adr/0002-ai-stateless.md`](docs/adr/0002-ai-stateless.md) — Servicio de IA stateless
- [`docs/adr/0003-anonimizacion-tres-puertas.md`](docs/adr/0003-anonimizacion-tres-puertas.md) — Anonimización en tres puertas
- [`docs/adr/0004-presupuesto-ram.md`](docs/adr/0004-presupuesto-ram.md) — Presupuesto de RAM y modelos por defecto
- [`docs/adr/0005-local-first-cifrado.md`](docs/adr/0005-local-first-cifrado.md) — Pivote local-first estricto, cifrado local y recuperación de clave
- [`docs/adr/0006-modelo-plantilla-nota-campo.md`](docs/adr/0006-modelo-plantilla-nota-campo.md) — Modelo lógico local (`Plantilla / Nota / Campo`) y versionado
- [`docs/adr/0007-telemetria-pii-free.md`](docs/adr/0007-telemetria-pii-free.md) — Lista blanca de egresos y reglas de telemetría PII-free
- [`docs/adr/0008-recorte-backend-mvp.md`](docs/adr/0008-recorte-backend-mvp.md) — Recorte del backend MVP y protocolo de reactivación de IA de servidor
- [`docs/adr/0009-eleccion-bd-local-cifrada.md`](docs/adr/0009-eleccion-bd-local-cifrada.md) — Elección de BD local cifrada (`Drift + SQLite3MultipleCiphers` en modo SQLCipher v4 vs `Isar`)
- [`docs/adr/0010-ocr-on-device-y-mapeo-heuristico.md`](docs/adr/0010-ocr-on-device-y-mapeo-heuristico.md) — Spike OCR on-device (`ML Kit Text Recognition` Latin offline) y mapeo heurístico a campos
- [`docs/adr/0011-motor-calculadoras-declarativo.md`](docs/adr/0011-motor-calculadoras-declarativo.md) — Motor declarativo de calculadoras basado en JSON `v1` (expresiones, unidades, redondeo y registro)
- [`docs/adr/0012-oauth-google-allowlist-demo-cerrada.md`](docs/adr/0012-oauth-google-allowlist-demo-cerrada.md) — OAuth con Google (ID token nativo), allowlist de beta cerrada, no auto-link y extensibilidad
- [`docs/telemetry-policy.md`](docs/telemetry-policy.md) — Política de telemetría PII-free (`v1`): qué se recolecta, qué está prohibido y garantías técnicas
- [`docs/rag/README.md`](docs/rag/README.md) — RAG clínico: artefactos `v0.1.0`, descarga verificada desde HF y contrato de integración offline
- [`docs/deploy-vps.md`](docs/deploy-vps.md) — Despliegue en VPS sin clonar el repo (GHCR multi-arch, Cloudflare Tunnel, backups y restore)
- [`docs/oauth-google-setup.md`](docs/oauth-google-setup.md) — Configuración paso a paso de Google Cloud OAuth (Web + Android SHA-1) y beta cerrada
- [`docs/password-reset-mail-setup.md`](docs/password-reset-mail-setup.md) — Configuración de envío de correo para recuperación de contraseña (Resend HTTP API, SMTP Gmail/Brevo y cambio rápido con `MAIL_PROVIDER`)
- [`docs/bench-fase1.md`](docs/bench-fase1.md) — Resultados de benchmarks Fase 1
- [`docs/mlkit-entity-extraction-spike.md`](docs/mlkit-entity-extraction-spike.md) — Spike #209: decisión no-go sobre ML Kit Entity Extraction para el filtro PII
- [`docs/document-import.md`](docs/document-import.md) — Importación de `.docx`/`.pdf` con fallback OCR (#212)
- [`docs/notebook.md`](docs/notebook.md) — Libreta inteligente: fragmentos, color/etiqueta, confianza y reasignación (#215)
