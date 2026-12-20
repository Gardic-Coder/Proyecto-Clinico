# ADR 0016 — Cadena de suministro: pins, locks, escaneos y procedencia

- **Estado:** Aceptado
- **Fecha:** 2026-12-05
- **Issue:** [#130](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/130) (SEC-09, Ola 2B)
- **Relacionado:** [ADR 0007](0007-telemetria-pii-free.md), [ADR 0008](0008-recorte-backend-mvp.md), [ADR 0014](0014-tls-trust-store.md), issue [#167](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/167)

## Contexto

El pipeline usaba actions por tag mutable, imágenes por tag (`latest`, `pg18`,
`8-alpine`), instalaciones Python sin hashes y descargas de modelos sin
verificación. Un compromiso de una action, una imagen base o una dependencia
podía llegar a producción sin fricción. Además no había SAST, SCA, secret
scanning ni escaneo de contenedores.

El repositorio es privado y está en plan free: no hay branch protection,
rulesets, GHAS ni code scanning. `ci/required` es un job agregador, no un
bloqueo técnico de merge.

## Decisión

1. **Actions fijadas por SHA de commit.** Formato
   `owner/action@<sha40> # vX.Y.Z`. `scripts/security/check-action-pins.sh`
   falla si aparece un tag o rama mutable.
2. **Imágenes fijadas por digest.** `imagen:tag@sha256:<64 hex>` en
   Dockerfiles, Compose y servicios de CI. `check-image-pins.sh` lo verifica.
   La imagen propia `ghcr.io/gardic-coder/mednexo-api` se despliega por tag
   inmutable `sha-*` y procedencia.
3. **Lockfiles Python con hashes.** `requirements.lock` y
   `requirements-dev.lock` se generan con `pip-compile --generate-hashes
   --allow-unsafe` en Python 3.13 y se instalan con
   `pip install --require-hashes --no-deps`. Go usa `go.sum` + `go mod verify`
   + `go mod tidy -diff`; Flutter usa `pubspec.lock`.
4. **Modelos verificados.** `services/ai/models.lock.json` fija URL/revisión y
   SHA-256 de spaCy, Whisper y los ONNX de RapidOCR. Whisper se descarga con
   una revisión concreta de Hugging Face, nunca `latest`. En staging/producción
   el servicio falla cerrado si el modelo no está predescargado y verificado.
5. **Escáneres obligatorios en `ci/required`.** `gitleaks`, `trivy fs`,
   `govulncheck`, `gosec`, `pip-audit` y `bandit`. Umbral: HIGH/CRITICAL con
   fix disponible; gosec/bandit en severidad media. Excepciones documentadas
   con caducidad en `docs/security-exceptions.md`.
6. **Dependabot** para actions, Go, Python, Flutter y Docker/Compose, con
   actualizaciones semanales agrupadas. Los PRs de Dependabot pasan por los
   mismos checks.
7. **Procedencia.** `docker/build-push-action` con `provenance: mode=max` y
   `sbom: true`. El pipeline verifica que el índice publicado contenga las
   atestaciones SLSA y SPDX con `docker buildx imagetools inspect`. La imagen se
   escanea con `trivy image` antes de publicar y por digest después.
   Las attestations nativas de GitHub (`actions/attest-build-provenance` +
   `gh attestation verify`) no están disponibles para repositorios privados
   user-owned; se registran como excepción temporal (EX-130-04) y se reevalúan
   si el repo pasa a una organización o se hace público.

## MinIO

`minio/minio` dejó de ser descargable anónimamente. Para no romper los perfiles
de IA se espejó la última imagen conocida en
`ghcr.io/gardic-coder/mednexo-minio@sha256:a1a8bd4ac40ad7881a245bab97323e18f971e4d4cba2c2007ec1bedd21cbaba2`.
Es una solución temporal, privada y sin upstream; el reemplazo por un servidor
S3 mantenido se sigue en **#167**. No afecta al MVP local-first ni a
`compose.prod`.

## Consecuencias

- **Positivas:** una action o imagen comprometida no se ejecuta por un tag
  movido; las dependencias quedan reproducibles; los modelos no cambian bajo
  los pies; hay evidencia de procedencia para la imagen GHCR.
- **Negativas:** más mantenimiento (regenerar locks, actualizar pins), más
  tiempo de CI y posibles falsos positivos en gosec/bandit. El espejo de MinIO
  requiere login GHCR en desarrollo.
- **Limitación de plataforma:** sin GitHub Pro, `ci/required` no bloquea el
  merge. Se recomienda activarlo; mientras tanto, el check queda visible y el
  equipo debe revisarlo manualmente.
- **Revisión:** al activar GitHub Pro/Team, convertir `ci/required` en required
  status check y evaluar `dependency-review-action`/code scanning si se
  habilita GHAS.
