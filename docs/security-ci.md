# Seguridad de la cadena de suministro en CI/CD (SEC-09 / #130)

Este documento es el runbook de los controles que protegen el pipeline y las
imágenes. Complementa el [ADR 0016](adr/0016-supply-chain-ci.md).

> **Alcance de esta primera PR de #130:** pins de actions/imágenes, lockfiles,
> modelos verificados y Dependabot. Los jobs de escaneo (`security`,
> `api-security`, `ai-security`) se añaden en la segunda PR de #130.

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

Dependabot también actualiza estos pins semanalmente y conserva el comentario.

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

### MinIO

`minio/minio` ya no está disponible públicamente. Hasta resolver **#167**, se
usa el espejo privado:

```
ghcr.io/gardic-coder/mednexo-minio:RELEASE.2025-09-07T16-13-09Z@sha256:a1a8bd4ac40ad7881a245bab97323e18f971e4d4cba2c2007ec1bedd21cbaba2
```

Requiere `docker login ghcr.io` para `make up-ai`/benchmarks. No afecta al MVP
(`make up`) ni a `compose.prod`.

## 3. Lockfiles Python

- `services/ai/requirements.txt` es la fuente editable.
- `requirements.lock` y `requirements-dev.lock` son generados; no editar a mano.
- Se instalan con `--require-hashes --no-deps`.

Regenerar:

```bash
make locks          # usa Python 3.13 en Docker
cd services/ai && python -m pip install --require-hashes --no-deps -r requirements-dev.lock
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

Para habilitar alertas y security updates (requiere admin del repo):

1. Settings → Code security → Dependabot alerts: **Enable**.
2. Dependabot security updates: **Enable**.

En plan free no hay GHAS, así que no se usa `dependency-review-action`; el gate
son los jobs de auditoría de CI.

## 7. Limitación de plataforma

Sin GitHub Pro/Team no se puede activar branch protection ni rulesets en un
repo privado. `ci/required` es el único check agregador y hoy es **advisory**:
el equipo debe revisarlo antes de mergear. Si se activa Pro, marcar
`ci/required` como required status check.
