# Scripts de supply chain

Estos scripts implementan los checks de la issue #130.

| Script | Qué hace |
|---|---|
| `check-action-pins.sh` | Falla si una action de `.github/workflows` no está fijada por SHA de 40 hex. |
| `check-image-pins.sh` | Falla si una imagen de Docker/Compose/CI no tiene `@sha256` o usa `:latest`. |
| `compile-locks.sh` | Regenera `requirements*.lock` con hashes usando Python 3.13 en Docker. |

## Actualizar una action

1. Resuelve el SHA del tag:
   ```bash
   gh api repos/OWNER/REPO/commits/vX.Y.Z -q .sha
   ```
2. Cambia `uses: owner/repo@vX.Y.Z` por:
   ```yaml
   uses: owner/repo@<sha40> # vX.Y.Z
   ```
3. Ejecuta `scripts/security/check-action-pins.sh`.

Dependabot actualiza estos pins semanalmente y conserva el comentario de versión.

## Actualizar una imagen

1. Resuelve el digest del índice multi-arch:
   ```bash
   docker buildx imagetools inspect imagen:tag \
     --format '{{json .Manifest.Digest}}'
   ```
2. Usa `imagen:tag@sha256:<digest>` en Dockerfiles, Compose y CI.
3. Ejecuta `scripts/security/check-image-pins.sh`.

## Actualizar dependencias Python

```bash
make locks        # regenera services/ai/requirements*.lock
make test-ai
```

Dependabot actualiza `requirements.txt`; el lock debe regenerarse en el mismo PR.

## Modelos

- `services/ai/models.lock.json` fija URL/revisión y SHA-256 de spaCy, Whisper y
  los ONNX de RapidOCR.
- `python -m app.tools.install_spacy` descarga y verifica spaCy.
- `python -m app.core.models check|whisper|rapidocr|spacy-wheel` verifica el
  manifiesto y los archivos.
- `make models` descarga Whisper en el volumen y lo verifica.
