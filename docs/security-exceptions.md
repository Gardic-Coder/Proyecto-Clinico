# Excepciones de seguridad (temporales)

Toda excepción a un control de seguridad debe registrarse aquí con:

- **ID** y control afectado.
- **Motivo** técnico.
- **Control compensatorio**.
- **Owner** y **fecha de caducidad**.
- **Issue** de seguimiento.

Sin fecha de caducidad no se acepta la excepción. Al vencer, el control vuelve a
ser bloqueante o se renueva con justificación.

| ID | Control | Motivo | Compensación | Owner | Caduca | Issue |
|---|---|---|---|---|---|---|
| EX-130-01 | Imagen MinIO fijada a un espejo privado en GHCR | `minio/minio` ya no se puede descargar anónimamente | Digest inmutable + escaneo `trivy image` + red interna; no está en `compose.prod`; Dependabot lo ignora porque no puede autenticarse a GHCR | @Gardic-Coder | 2026-03-31 | #167 |
| EX-130-02 | Paquetes `apt` de `ai.Dockerfile` sin versión exacta | Debian no publica versiones estables en el repo base | Imagen base por digest + `trivy image`/`trivy fs`; se revisa al actualizar la base | @Gardic-Coder | 2026-06-30 | #130 |
| EX-130-03 | `ci/required` no bloquea merges | Repo privado en plan free sin branch protection/rulesets | Revisión manual obligatoria del check + CODEOWNERS | @Gardic-Coder | 2026-06-30 | #130 |
| EX-130-04 | Attestations nativas de GitHub para la imagen GHCR | No disponibles para repos privados user-owned | BuildKit `provenance: mode=max` + SBOM SPDX en el registro + digest inmutable + trivy image | @Gardic-Coder | 2026-06-30 | #130 |

## Historial

- 2026-12-05: creado con las excepciones iniciales de #130.
