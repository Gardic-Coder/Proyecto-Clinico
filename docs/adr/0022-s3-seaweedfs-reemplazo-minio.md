# ADR 0022 — Reemplazo de MinIO por SeaweedFS como almacenamiento S3 mantenido (#167 / SEC-09)

- **Estado:** Aceptado
- **Fecha:** 2026-12-23
- **Issue:** [#167](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/167)
- **Relacionado:** [ADR 0008](0008-recorte-backend-mvp.md), [ADR 0016](0016-supply-chain-ci.md), [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md)

## Contexto
La imagen pública `minio/minio` dejó de estar disponible de forma anónima (HTTP 401/410) y el espejo temporal privado en GHCR (`ghcr.io/gardic-coder/mednexo-minio`) requiere autenticación manual y carece de soporte de seguridad a largo plazo. Además, el servicio S3 ahora soporta tanto **media transitoria de OCR/ASR/PWA** como **blobs cifrados Zero-Knowledge** (`sync`).

## Decisión
Se sustituye MinIO por **SeaweedFS** (`chrislusf/seaweedfs:3.85`, fijado por digest `@sha256:49312939c00c01e5ee6afbd7d728b18027821d3764c35a797a72acd4fdf3296a`):
- Licencia Apache-2.0, mantenimiento activo y publicación pública en Docker Hub (sin espejo privado en GHCR).
- Compatible 100 % con el cliente `minio-go/v7` (`BucketLookupPath`) en `apps/api/internal/platform/blob`.
- Activado en los perfiles Compose `ocr`, `asr`, `all` y `sync` con healthcheck HTTP (`/cluster/status`) y red interna aislada.
- `blob.Store.PutWithTTL` etiqueta todos los artefactos de media transitoria con TTL/expiración UTC para purga automática; los blobs cifrados ZK conviven en prefijo dedicado sin exponer texto plano.

## Acción operativa pendiente
- Eliminar el paquete temporal `ghcr.io/gardic-coder/mednexo-minio` desde la interfaz de GitHub Packages tras mergear este cambio.
