# Scripts de supply chain

Estos scripts implementan los checks de la issue #130.

| Script | Qué hace |
|---|---|
| `check-action-pins.sh` | Falla si una action de `.github/workflows` no está fijada por SHA de 40 hex. |
| `check-image-pins.sh` | Falla si una imagen de Docker/Compose/CI no tiene `@sha256` o usa `:latest`. |
| `compile-locks.sh` | Regenera `requirements*.lock` con hashes usando Python 3.13 en Docker. |
| `install-tools.sh` | Instala gitleaks, trivy, pip-audit, bandit, govulncheck y gosec en `.tools/` con checksums. |
| `scan.sh` | Ejecuta todos los controles en local. |
| `scan-secrets.sh` | gitleaks sobre el árbol actual. |
| `scan-fs.sh` | trivy fs (vulnerabilidades + misconfig). |
| `scan-python.sh` | pip-audit + bandit + self-test. |
| `selftest.sh` | Comprueba que pip-audit y gitleaks detectan fixtures vulnerables/falsos. |
| `scan-go.sh` | go mod verify/tidy-diff + govulncheck + gosec. |
| `scan-image.sh` | trivy image sobre una imagen/tag/digest. |

## Uso rápido

```bash
make security          # instala .tools y ejecuta todos los escáneres
make security-pins     # solo pins + manifiesto (sin red)
scripts/security/install-tools.sh secrets,fs
scripts/security/scan-image.sh mednexo-api:test
```

`.tools/` está en `.gitignore`. Los jobs de CI usan los mismos scripts.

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

## Actualizar herramientas

Las versiones y checksums viven en `scripts/security/versions.env`; las
dependencias Python de las herramientas en `requirements-tools.txt` (regenerar
con pip-compile en Python 3.13 y commitear `requirements-tools.lock`). Tras
cambiar una versión, borra la herramienta de `.tools/` y vuelve a ejecutar
`install-tools.sh`.

## Modelos

- `services/ai/models.lock.json` fija URL/revisión y SHA-256 de spaCy, Whisper y
  los ONNX de RapidOCR.
- `python -m app.tools.install_spacy` descarga y verifica spaCy.
- `python -m app.core.models check|whisper|rapidocr|spacy-wheel` verifica el
  manifiesto y los archivos.
- `make models` descarga Whisper en el volumen y lo verifica.
