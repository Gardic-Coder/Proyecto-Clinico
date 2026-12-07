# MedNexo *(nombre provisional)*

**MedNexo** es una aplicación diseñada para médicos, estudiantes de medicina y profesionales de carreras afines que agiliza la creación de evoluciones, notas médicas, ingresos e informes clínicos a partir de plantillas editables y captura asistida por IA (fotos multipágina, documentos y dictado).

La arquitectura sigue un enfoque **local-first cifrado** orientado a la privacidad: las historias, pacientes, plantillas y notas residen cifradas en el dispositivo del profesional (SQLCipher v4 + Android Keystore). Ningún identificador personal (PII) sale del dispositivo sin pasar por una capa de **seudonimización determinista fail-closed** (contrato único en [`packages/contracts/schemas/pii-tokens.v1.schema.json`](packages/contracts/schemas/pii-tokens.v1.schema.json), ver [ADR 0019](docs/adr/0019-ia-servidor-seudonimizada-tee-cuotas.md) y [ADR 0021](docs/adr/0021-mlkit-entity-extraction-pii.md)).

> **Aviso importante:** MedNexo **no reemplaza ni busca sustituir el criterio médico**. Es una herramienta de apoyo documental y administrativo para agilizar la documentación clínica.

---

## Estado Actual del Proyecto (Rumbo a Beta Cerrada)

El objetivo inmediato de la **primera beta cerrada (Android)** es el módulo de **notas médicas y plantillas**:
1. Crear, editar, duplicar y eliminar plantillas personalizadas (protegiendo las plantillas base oficiales).
2. Redactar y gestionar notas clínicas estructuradas sobre esas plantillas.
3. Llenar plantillas directamente desde **una o varias fotos** usando **mapeo heurístico on-device** (versión Base) y **mapeo semántico con embeddings + RAG** (versión Pro), sentando la base de sinergia para sugerencia CIE-10, consulta longitudinal del paciente y adaptación al vocabulario del médico.

### Lo que ya está implementado
- **Persistencia local-first cifrada (`apps/mobile/lib/storage/`):** base de datos única `Drift` + `SQLite3MultipleCiphers` (SQLCipher v4, esquema **`v4`**) con DEK de 256 bits en Android Keystore, exclusión de backups del SO, migraciones *forward-only* con respaldo previo y recuperación segura (`StorageRecoveryScreen`).
- **Plantillas clínicas v2 (`apps/mobile/lib/templates/` y `lib/features/templates/`):** CRUD completo de plantillas de usuario, versionado *Copy-on-Write*, importación/exportación JSON v2 (`#207`) y protección en 3 capas (UI, registro y almacenamiento) de las 4 plantillas oficiales base (`SOAP`, `Evolución`, `Ingreso`, `Laboratorio`).
- **Notas médicas, pacientes y documentos (`apps/mobile/lib/features/notes/`, `lib/patients/`, `lib/features/import/`):** editor dinámico para los 8 tipos de campo, autoguardado cifrado, búsqueda FTS5 sin tildes, paciente activo + timeline local (`#208`) e importación de `.docx` y `.pdf` con fallback OCR local (`#212`).
- **Pipeline on-device de captura, OCR, PII y mapeo heurístico (`apps/mobile/lib/ai/`, `lib/notes/services/`):**
  - OCR 100 % offline con `google_mlkit_text_recognition` Latin (~363 ms p50, CER 5.10 %, [ADR 0010](docs/adr/0010-ocr-on-device-y-mapeo-heuristico.md)) y tren multipágina (`PageTrainScreen`, hasta 10 páginas, `#211`).
  - Orquestador de ingesta multi-fuente a fragmentos (`IngestionOrchestrator`, `#213`), gestión de fragmentos con deshacer/rehacer (`NoteFragmentService`, `#204`) y mapeo heurístico a campos (`HeuristicFieldMapBackend`, `#29`, Exact-F1 0.9842).
  - Filtro PII determinista fail-closed de 2 capas locales (`PiiFilter`, `#210`, 0 fugas en 573+ casos del corpus `#214`).
- **Autenticación, cuenta y telemetría PII-free (`apps/api`, `apps/mobile/lib/features/auth/`):** registro/login con allowlist `DEMO_MODE` para beta cerrada, Google OAuth (`id_token` JWKS), rotación de refresh tokens, recuperación de contraseña (`#97`, Resend/SMTP), gestión de cuenta y endpoints de telemetría PII-free con purga automática por retención (90 d eventos / 60 d errores).
- **Calculadoras clínicas offline (`apps/mobile/lib/calculators/`):** motor declarativo JSON `v1` (ADR 0011) con 7 calculadoras oficiales listas.

### En integración inmediata para la Beta Cerrada
- **Conexión UI del flujo «Foto(s) → Plantilla»:** conectar `PageTrainScreen → IngestionOrchestrator → HeuristicFieldMapBackend → NoteFragmentService → NoteEditorScreen` con revisión visual de fragmentos.
- **Migración e integración de Embeddings + RAG clínico (Pro):** incorporar el modelo de embeddings y el índice RAG (servidor `pgvector` y soporte local) para mapeo semántico de campos, sugerencia CIE-10, consulta longitudinal del paciente y aprendizaje de vocabulario del médico (`user_anchors` / `embeddings` en esquema `v5`).
- **Telemetría cliente + recuperación de contraseña:** conectar el envío opt-in de telemetría PII-free desde `ApiClient` y habilitar `ENABLE_PASSWORD_RECOVERY=true` en el build beta.

### Diferido para actualizaciones futuras
- Sincronización en nube Zero-Knowledge (primitivas criptográficas en `apps/mobile/lib/security/`, sin endpoints ni sync engine todavía; ver [ADR 0018](docs/adr/0018-pwa-ios-nube-zero-knowledge.md)).
- Cliente Web/PWA completo (actualmente solo shell de compilación en `lib/web/web_shell.dart`).
- ASR/Whisper (on-device y servidor) más allá del dictado nativo del teclado Android.
- Módulos futuros de ECGs/monitores e imagenología diagnóstica.

---

## Roadmap

| Etapa | Alcance | Estado |
|---|---|---|
| **Base & Privacidad** | Monorepo, auth + Google OAuth + allowlist beta, DeID en 3 puertas, BD local cifrada SQLCipher v4 (`v1 → v4`), benchmarks base y hardening CI. | Completada |
| **Núcleo Clínico Local** | Plantillas v2 + protección de plantillas base, CRUD de notas, pacientes + timeline, OCR on-device multipágina, importación `.pdf`/`.docx`, filtro PII (`0` fugas), orquestador de ingesta y mapeo heurístico. | Completada en dominio / **conectando UI** |
| **Beta Cerrada (Actual)** | Flujo UI completo **Foto(s) → Plantilla** (heurístico Base + embedding/RAG Pro), base de CIE-10, `user_anchors` para vocabulario del médico y telemetría PII-free activa. | **En curso** |
| **Post-Beta** | Nube Zero-Knowledge + sync multidispositivo, PWA/iOS, RAG offline DLC y mejoras de ASR/voz clínica. | Planificada |
| **Futuro** | Módulos especializados de ECG/signos vitales e imagenología médica. | Planificada |

---

## Arquitectura

```text
Teléfono Android (Flutter, local-first cifrado)
  ├── SQLCipher v4 (Drift + sqlite3mc, esquema v4, DEK en Android Keystore)
  ├── Plantillas v2 + Notas + Pacientes + Fragmentos + Calculadoras offline
  ├── OCR on-device (ML Kit Latin + PageTrain) + Importador PDF/DOCX
  ├── IngestionOrchestrator + HeuristicFieldMapper + PiiFilter (2 capas, solo RAM)
  └── HTTPS ──> Go API (auth, OAuth, password-reset, telemetry PII-free, capabilities)
                  ├── Postgres 18 + pgvector (cuentas, sesiones, telemetría; futuro índice RAG)
                  └── [Opcional SERVER_AI_ENABLED=true] Redis + MinIO + Worker + Python FastAPI (stateless)
```

- La IA en servidor es **stateless** y nunca accede a datos clínicos identificables sin seudonimizar.
- En el despliegue MVP (`SERVER_AI_ENABLED=false`), solo corren `api` y `postgres` (ver [ADR 0008](docs/adr/0008-recorte-backend-mvp.md)).

---

## Requisitos

- Docker + Compose v2
- Go `1.27.4` (o compilación vía Docker)
- Python `3.13` para `services/ai`
- Flutter `3.44+` y Android SDK (para compilar la app móvil)

---

## Arranque del Servidor

```bash
# Arranque rápido en 1 comando (crea .env, levanta API + Postgres, espera /readyz y siembra usuarios dev):
make dev

# Verificar lint, tests y compose en local:
make check

# Modos manuales:
make up                # API + Postgres en modo MVP (requiere .env con secretos)
make seed              # siembra idempotente de usuarios dev + smoke check MVP

# Modos con IA de servidor legacy (requieren SERVER_AI_ENABLED=true, ver ADR 0008):
make models            # descarga Whisper small (~480 MB) a infra/models
make up-ai             # stack completo con OCR + ASR en servidor
make up-ocr            # solo OCR + DeID en servidor
make up-asr            # solo ASR + DeID en servidor

make ps
curl -s http://127.0.0.1:8080/readyz
```

`make dev` genera secretos aleatorios en `.env` la primera vez. `make up` falla a propósito si `.env` conserva placeholders.

> Usuarios de desarrollo sembrados por `make dev` / `make seed`: `medico@mednexo.local` y `estudiante@mednexo.local` (contraseña `mednexo-dev-1234`). El fixture sintético de plantillas y notas locales vive en [`packages/contracts/fixtures/dev-seed.json`](packages/contracts/fixtures/dev-seed.json) y nunca se envía al servidor ni se incluye en el APK release.

Puertos publicados en desarrollo:

| Puerto | Bind | Servicio | Nota |
|---|---|---|---|
| `8080` | `0.0.0.0` | API Go | En Android debug físico se accede vía `adb reverse tcp:8080 tcp:8080` (`127.0.0.1:8080`); las IPs LAN ya no están permitidas en cleartext. |
| `5433` | `127.0.0.1` | Postgres 18 (`pgvector`) | `5432` suele estar ocupado por un Postgres local. |
| `9001` | `127.0.0.1` | MinIO (consola, solo perfil IA) | La API S3 (`9000`) queda solo en red interna. |
| `8001` / `8002` | `127.0.0.1` | `ai-ocr` / `ai-asr` | Solo en `compose.bench.yaml`; exigen `X-Internal-Token`. |

---

## Flujo de Trabajo, CI y Compilación de APK

La guía completa de ramas (`develop` / `master`), commits, PRs y política de CI está en **[`CONTRIBUTING.md`](CONTRIBUTING.md)**.

> **Política de CI y Dependabot (`#262`):** para conservar cuota de minutos en GitHub Actions, los workflows no corren automáticamente en cada push/PR ni en cada merge a `master`, y Dependabot está pausado (`open-pull-requests-limit: 0`). El CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) se dispara manualmente vía `workflow_dispatch` o etiquetando la PR con `run-ci` / `run-ci-full`, y el release de APK ([`.github/workflows/build-apk.yml`](.github/workflows/build-apk.yml)) se dispara manualmente vía `workflow_dispatch` sobre `master`.

Para desarrollo local en Android (debug):
```bash
adb reverse tcp:8080 tcp:8080
cd apps/mobile && flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8080
```
El build `--release` exige `KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` y `KEY_PASSWORD` (ver [`apps/mobile/README.md`](apps/mobile/README.md)).

---

## API HTTP (v1)

| Método | Ruta | Auth | Descripción |
|---|---|---|---|
| `GET` | `/healthz` | No | Liveness de la API |
| `GET` | `/readyz` | No | Estado de Postgres y módulos opcionales (`mode: "mvp" \| "server-ai"`) |
| `GET` | `/privacy` | No | Política de Privacidad HTML |
| `GET` | `/v1/auth/providers` | No | Métodos de acceso activos (`password`, `google`, `password_reset`, `demo_mode`) |
| `POST` | `/v1/auth/register` | No | Registro email + password (mín. 10 chars; respeta allowlist si `DEMO_MODE=true`) |
| `POST` | `/v1/auth/login` | No | Emite access token (15 min) + refresh token (30 d) |
| `POST` | `/v1/auth/oauth/google` | No | Verifica `id_token` de Google (JWKS, sin auto-link) y emite tokens propios |
| `POST` | `/v1/auth/password-reset/request` | No | Solicita token temporal de 256 bits por correo (Resend o SMTP) |
| `POST` | `/v1/auth/password-reset/confirm` | No | Valida token de un solo uso (máx. 5 intentos), cambia contraseña y revoca sesiones |
| `POST` | `/v1/auth/refresh` | No | Rotación transaccional de refresh token con detección de reuso |
| `POST` | `/v1/auth/logout` | No | Revoca refresh token |
| `POST` | `/v1/auth/change-password` | Bearer | Cambia contraseña y revoca sesiones previas (`409` en cuentas OAuth-only) |
| `GET` | `/v1/me` | Bearer | Perfil del usuario autenticado (`id`, `email`, `has_password`, `created_at`) |
| `DELETE` | `/v1/me` | Bearer | Elimina cuenta y datos asociados |
| `GET` | `/v1/capabilities` | Bearer | Módulos de IA habilitados en el servidor |
| `POST` | `/v1/telemetry/events` | Bearer | Ingesta de lote (`1..50`) de eventos PII-free del catálogo cerrado (`202`) |
| `POST` | `/v1/telemetry/errors` | Bearer | Reporte técnico de errores sanitizado (`202`) |
| `POST` | `/v1/deid/scan` | Bearer | *(Solo `SERVER_AI_ENABLED=true`)* Escaneo/anonimización sin persistencia |
| `POST` / `GET` / `DELETE` | `/v1/jobs[/{id}]` | Bearer | *(Solo `SERVER_AI_ENABLED=true`)* Jobs asíncronos legacy OCR/ASR |

---

## Calidad de Modelos y Benchmarks

```bash
make bench-dataset      # fixtures sintéticos
make bench-ocr          # CER, términos clínicos, latencia
make bench-audio        # WER, RTF
make bench-deid         # fugas y recall en el corpus sintético
make bench-deid-hard    # fugas en la suite adversarial held-out
make bench-mlkit-entity # techo de recall de ML Kit Entity Extraction (#209)
```

Resultados en `bench/results/` e informes en [`docs/bench-fase1.md`](docs/bench-fase1.md) y [`docs/pii-corpus.md`](docs/pii-corpus.md). Criterio de aceptación PII: **0 fugas** y recall ≥ 0.98 en identificadores directos.

---

## Documentación Técnica

### Guías principales
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — Flujo de ramas, commits, PRs, CI bajo demanda y releases
- [`apps/mobile/README.md`](apps/mobile/README.md) — Guía de la aplicación móvil Android
- [`docs/adr/README.md`](docs/adr/README.md) — Índice completo de ADRs (`0001`–`0021`)

### Dominio clínico, IA y privacidad
- [`docs/database-migrations.md`](docs/database-migrations.md) — Esquema SQLCipher `v1 → v4` y política de migraciones
- [`docs/templates.md`](docs/templates.md) — Plantillas v2, protección de semillas e import/export (`#207`)
- [`docs/patients.md`](docs/patients.md) — Pacientes, encuentros y timeline local (`#208`)
- [`docs/fragments.md`](docs/fragments.md) — Fragmentos clínicos y `NoteFragmentService` (`#204`)
- [`docs/ocr-on-device.md`](docs/ocr-on-device.md) — OCR local ML Kit y tren multipágina (`#27`, `#211`)
- [`docs/document-import.md`](docs/document-import.md) — Importación de `.docx`/`.pdf` con fallback OCR (`#212`)
- [`docs/ingestion-orchestrator.md`](docs/ingestion-orchestrator.md) — Orquestador de ingesta multi-fuente (`#213`)
- [`docs/field-mapping.md`](docs/field-mapping.md) — Mapeo heurístico y contratos de mapeo de campos (`#29`)
- [`docs/asr-and-dictation.md`](docs/asr-and-dictation.md) — Dictado nativo y política ASR (`#28`)
- [`docs/pii-filter.md`](docs/pii-filter.md) — Filtro PII determinista y contrato de tokens (`#210`)
- [`docs/pii-corpus.md`](docs/pii-corpus.md) — Corpus adversarial PII de 573+ casos y gate de fugas (`#214`)
- [`docs/mlkit-entity-extraction-spike.md`](docs/mlkit-entity-extraction-spike.md) — Spike `#209` (no-go ML Kit Entity Extraction)
- [`docs/zk-encryption.md`](docs/zk-encryption.md) — Criptografía Zero-Knowledge cliente (`#251`)
- [`docs/platform-capabilities.md`](docs/platform-capabilities.md) — Capacidades por plataforma Android/iOS/Web (`#248`)
- [`docs/telemetry-policy.md`](docs/telemetry-policy.md) — Política de telemetría PII-free (`v1`)
- [`docs/rag/README.md`](docs/rag/README.md) — RAG clínico: artefactos `v0.1.0`, descarga verificada desde HF y contrato de integración offline

### Operación, despliegue y seguridad
- [`docs/deploy-vps.md`](docs/deploy-vps.md) — Despliegue en VPS (GHCR, Cloudflare Tunnel, backups y restore)
- [`docs/deploy/cloudflare-edge-hardening.md`](docs/deploy/cloudflare-edge-hardening.md) — Endurecimiento de borde en Cloudflare
- [`docs/oauth-google-setup.md`](docs/oauth-google-setup.md) — Configuración de Google OAuth y beta cerrada
- [`docs/password-reset-mail-setup.md`](docs/password-reset-mail-setup.md) — Configuración de correo (Resend / SMTP)
- [`docs/ai-service-hardening.md`](docs/ai-service-hardening.md) — Endurecimiento del servicio de IA
- [`docs/security-ci.md`](docs/security-ci.md) y [`docs/security-exceptions.md`](docs/security-exceptions.md) — Escaneos de seguridad y excepciones
- [`docs/bench-fase1.md`](docs/bench-fase1.md) — Resultados de benchmarks Fase 1
