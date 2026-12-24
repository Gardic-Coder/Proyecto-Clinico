# Seguridad de la cadena de suministro en CI/CD (SEC-09 / #130)

Este documento es el runbook de los controles que protegen el pipeline y las
imágenes. Complementa el [ADR 0016](adr/0016-supply-chain-ci.md).

## 1. Actions fijadas por SHA

Todas las actions de `.github/workflows/*.yml` deben usar el SHA completo del
commit y un comentario con la versión:

```yaml
- uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
```

Verificación local:

```bash
scripts/security/check-action-pins.sh
```

Para actualizar:

```bash
gh api repos/OWNER/REPO/commits/vX.Y.Z -q .sha
```

Dependabot está configurado para actualizar estos pins conservando el comentario *(actualmente pausado con `open-pull-requests-limit: 0` por política `#262`, ver [`CONTRIBUTING.md`](../CONTRIBUTING.md))*.

## 2. Imágenes fijadas por digest

Formato:

```yaml
image: python:3.13-slim@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7
```

Verificación:

```bash
scripts/security/check-image-pins.sh
```

Resolver un digest:

```bash
docker buildx imagetools inspect imagen:tag --format '{{json .Manifest.Digest}}'
```

La imagen propia `ghcr.io/gardic-coder/mednexo-api` se despliega por tag
`sha-<short>` (inmutable) o por digest; no se pinnea en Compose porque el tag
lo elige el despliegue.

### Almacenamiento S3 compatible (SeaweedFS, #167)

El espejo temporal privado `ghcr.io/gardic-coder/mednexo-minio` fue reemplazado por **SeaweedFS** (`chrislusf/seaweedfs:3.85@sha256:49312939c00c01e5ee6afbd7d728b18027821d3764c35a797a72acd4fdf3296a`), público, mantenido y compatible con `minio-go/v7` (ver [ADR 0022](adr/0022-s3-seaweedfs-reemplazo-minio.md)). Ya no requiere `docker login ghcr.io` para perfiles `ocr`/`asr`/`all`/`sync`.

## 3. Lockfiles Python y reproducibilidad (SEC-20 / #141)

- `services/ai/requirements.txt`, `bench/requirements.txt` y `scripts/rag/requirements.txt` son las fuentes editables.
- Sus correspondientes `requirements.lock` (y `services/ai/requirements-dev.lock`) están fijados con versiones exactas y `--hash=sha256:`; no editar a mano.
- Se instalan siempre con `--require-hashes --no-deps`.
- **Importante:** los directorios `.venv/` locales nunca son fuente de verdad y están ignorados por git; si se desincronizan deben eliminarse y recrearse desde `requirements.lock`.

Regenerar y verificar integridad multiplataforma (incluye `distributionSha256Sum` de Gradle 9.1.0 y `apps/mobile/android/gradle/verification-metadata.xml`):

```bash
make locks                                        # regenera locks con Python 3.13 en Docker
python scripts/security/check-integrity.py --selftest
```

Dependabot actualiza `requirements.txt`; el PR debe incluir el lock regenerado.

## 4. Go y Flutter

```bash
cd apps/api && go mod verify && go mod tidy -diff
cd apps/mobile && flutter pub get
git diff --exit-code -- pubspec.lock
```

## 5. Modelos

`services/ai/models.lock.json` contiene URL/revisión y SHA-256 de:

- spaCy `es_core_news_md` 3.8.0 (rueda oficial).
- Whisper `Systran/faster-whisper-small` en la revisión
  `536b0662742c02347bc0e980a01041f333bce120`.
- ONNX de RapidOCR `PP-OCRv5` (detección, clasificación y reconocimiento latin).

Comandos:

```bash
cd services/ai
python -m app.tools.install_spacy       # descarga + verifica spaCy
python -m app.core.models check         # valida el manifiesto
python -m app.core.models rapidocr      # verifica los ONNX instalados
python -m app.core.models whisper --dir /models/whisper-small
```

`make models` descarga Whisper en el volumen y lo verifica. En staging y
producción, `AI_ALLOW_MODEL_DOWNLOAD=false` obliga a predescargar y falla
cerrado si falta el modelo.

## 6. Dependabot

`.github/dependabot.yml` cubre `github-actions`, `gomod`, `pip`, `pub`,
`docker` y `docker-compose`, con schedule semanal y grupos minor/patch.

El espejo privado de MinIO se ignora (`*mednexo-minio*`) porque Dependabot no
puede autenticarse contra GHCR; se actualizará al resolver #167.

También se mantienen retenidas actualizaciones incompatibles con el stack
actual hasta una migración planificada:

- `python >=3.14` (la imagen y `requires-python` están en 3.13).
- `av >=19` (rompe faster-whisper 1.2).
- `opencv-python-headless >=5` (salto major de OCR).
- `sqlite3 >=3.6` (requiere meta >=1.19; Flutter 3.44.6 pinnea 1.18).

Para habilitar alertas y security updates (requiere admin del repo):

1. Settings → Code security → Dependabot alerts: **Enable**.
2. Dependabot security updates: **Enable**.

En plan free no hay GHAS, así que no se usa `dependency-review-action`; el gate
son los jobs de auditoría de CI.

## 7. Escáneres

Las herramientas se instalan en `.tools/` con versiones y checksums fijados en
`scripts/security/versions.env` y `scripts/security/requirements-tools.lock`:

| Herramienta | Uso | Umbral |
|---|---|---|
| `gitleaks` | secretos en el árbol actual | cualquier hallazgo |
| `trivy fs` | dependencias + misconfig de Docker/Compose | HIGH/CRITICAL con fix |
| `trivy image` | imagen API publicada | HIGH/CRITICAL con fix |
| `pip-audit` | lock de producción de IA | cualquier CVE conocido |
| `bandit` | código Python | severidad media |
| `govulncheck` | dependencias Go alcanzables | cualquier vulnerabilidad |
| `gosec` | código Go | severidad media |

Comandos:

```bash
make security                 # instala .tools y ejecuta todo
make security-pins            # solo pins + manifiesto (rápido)
scripts/security/scan.sh      # equivalente a make security
scripts/security/scan-image.sh mednexo-api:test
```

El self-test de `pip-audit` usa
`scripts/security/fixtures/vulnerable-requirements.txt` y falla si el escáner
no detecta la dependencia vulnerable. Las excepciones van en
[`security-exceptions.md`](security-exceptions.md) con caducidad.

Jobs de CI:

- `security` (siempre): pins, gitleaks, trivy fs, manifiesto y self-test.
- `api-security` (si cambia API): govulncheck, gosec, trivy image amd64.
- `ai-security` (si cambia IA): pip-audit + bandit.

Los tres están en `ci/required`, junto con `mobile-release`.

### Suite de regresión de seguridad y Threat Model (SEC-18 / #139)

El modelo de amenazas STRIDE completo por componente (Android/iOS, PWA/Web, API Go, Media/RAG/LLM, Nube ZK, KDF, Sync y CI) se mantiene en [`docs/threat-model.md`](threat-model.md).

La suite de regresión de cliente en `apps/mobile/test/security/security_regression_suite_test.dart` se ejecuta dentro del job `mobile` (`ci/required`) y valida automáticamente:
- Fuzzing adversario del filtro PII / DeID con fixtures sintéticos (cero PHI real).
- Rechazo de blob swapping, manipulación de AAD, downgrade/DoS de KDF e IDOR entre dos usuarios en ZK + Sync.
- Reglas PWA: ausencia de PHI en `CacheStorage`/IndexedDB, prohibición de `localStorage` y cabeceras anti-XSS/clickjacking (`CSP`, `X-Frame-Options`, `HSTS`, `CORP`, `no-store`).
- Hardening TLS (`ServerUrl`, pinning SPKI `#151`) y SEC-17 (`FLAG_SECURE` + degradación segura anti-root `#138`).

## 8. Procedencia de la imagen GHCR

`publish-api` hace:

1. Build amd64 local + `trivy image` antes de publicar.
2. Build multi-arch con `provenance: mode=max` y `sbom: true`.
3. Verifica que el índice publicado contenga SLSA/SPDX.
4. Escanea la imagen publicada por digest.

Verificación manual:

```bash
docker login ghcr.io
docker buildx imagetools inspect \
  ghcr.io/gardic-coder/mednexo-api@sha256:<digest> \
  --format '{{json .Provenance}}'
docker buildx imagetools inspect \
  ghcr.io/gardic-coder/mednexo-api@sha256:<digest> \
  --format '{{json .SBOM}}'
```

Producción debe desplegar un tag `sha-<short>` o el digest, no `develop`/`latest`.

> **Limitación:** las attestations nativas de GitHub
> (`actions/attest-build-provenance` / `gh attestation verify`) no están
> disponibles para repos privados user-owned. Se usa la procedencia/SBOM de
> BuildKit en el registro y se registra la excepción **EX-130-04**. Si el repo
> pasa a una organización o se hace público, añadir la atestación nativa.

## 9. Limitación de plataforma

Sin GitHub Pro/Team no se puede activar branch protection ni rulesets en un
repo privado. `ci/required` es el único check agregador y hoy es **advisory**:
el equipo debe revisarlo antes de mergear. Si se activa Pro, marcar
`ci/required` como required status check.
