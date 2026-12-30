# Hardening de Infraestructura, Retención, Secretos y Alertas (#34)

> Runbook operativo para mantener el servidor de MedNexo (API, Postgres+pgvector, PWA HTTPS, S3 compatible y TEE/OpenRouter) estable en beta sin intervención manual.

## 1. Arquitectura de red interna y servicios

| Servicio | Red / Exposición | Hardening |
|---|---|---|
| **Postgres (`pgvector/pgvector:pg18`)** | Solo red interna `internal` (0 puertos públicos) | Límites CPU/RAM, backups cifrados/firmados (`backup-postgres.sh`, SEC-14) |
| **API Go (`mednexo-api`)** | Solo `127.0.0.1:8080` + red `internal` | `read_only: true`, `no-new-privileges:true`, Docker secrets (`compose.secrets.override.yaml`) |
| **PWA Hosting (HTTPS)** | Cloudflare Pages / `Caddyfile.pwa.example` | HSTS preload, CSP estricta, CORP `same-origin`, `Cache-Control: no-store` en `/v1/*` (`docs/deploy/pwa-runbook.md`) |
| **Almacenamiento S3 compatible** | Red interna / TLS obligatorio | Bucket privado, cifrado en reposo, TTL de media transitoria ≤ 1 h (`#167`) |
| **Proveedor TEE / OpenRouter** | Salida HTTPS con allowlist + ZDR + `allow_fallbacks: false` | Presupuesto mensual acotado y kill switch `SERVER_AI_ENABLED=false` |

## 2. Gestión y rotación de secretos (Docker secrets)

Usar `infra/deploy/compose.secrets.override.yaml` para inyectar secretos como archivos de solo lectura bajo `/run/secrets/*` (`chmod 600` en host):

| Secreto | Periodicidad de rotación | Procedimiento seguro |
|---|---|---|
| `JWT_SECRET` | Cada 90 días o incidente | Rotar con ventana de convivencia o forzar re-login coordinado |
| `POSTGRES_PASSWORD` | Cada 180 días | `ALTER USER mednexo WITH PASSWORD ...`, actualizar secret y reiniciar API |
| `MAPPING_KEY` / `AI_TOKEN` | Cada 90 días | Actualizar secret y reiniciar `api` y `ai` coordinadamente |
| `OPENROUTER_API_KEY` / `S3_SECRET_KEY` | Cada 90 días | Generar nueva credencial, desplegar, verificar `/readyz`, revocar anterior |
| Claves de backup (`BACKUP_ENC_KEY` / Ed25519) | Cada 180 días | Incrementar `BACKUP_KEY_VERSION`, conservar clave previa 90 días en bóveda offsite |

## 3. Retención y rotación de métricas y logs

- **Logs de contenedores Docker:** rotación automática `max-size: 10m`, `max-file: 3` (sin cuerpos HTTP ni PHI).
- **Retención en Postgres (`infra/deploy/prune-metrics.sql`):**
  - `telemetry_events`: **90 días**
  - `telemetry_errors`: **60 días**
  - `audit_log`: **180 días**
  - `refresh_tokens` expirados: **30 días**
- **Cron diario recomendado (03:30 UTC):**
  ```cron
  30 3 * * * cd /opt/mednexo && docker compose -f compose.prod.yaml exec -T postgres psql -U mednexo -d mednexo -v ON_ERROR_STOP=1 < prune-metrics.sql >> /opt/mednexo/logs/prune.log 2>&1
  ```

## 4. Alertas operativas (`infra/deploy/health-and-alerts.sh`)

| Alerta | Umbral | Acción inmediata |
|---|---|---|
| Disponibilidad API (`/healthz`, `/readyz`) | Fallo consecutivo | Revisar `docker compose logs --tail=100 api`, ejecutar rollback si coincide con deploy |
| Uso de disco VPS | ≥ 85 % | Revisar rotación de backups/imágenes (`docker image prune -f`) |
| Frescura de backup cifrado | > 26 horas | Ejecutar `./backup-postgres.sh` manual y revisar `backups/cron.log` |
| Tasa de errores 5xx / fallo TEE | > 2 % en 10 min | Activar kill switch `SERVER_AI_ENABLED=false` (la app cae a local) |
| Coste diario/mensual IA | ≥ 80 % presupuesto (warning) / 100 % (kill switch) | Reducir cuota Base o pausar IA servidor hasta siguiente ciclo |

## 5. Runbook de Rollback (API, PWA, Postgres e IA)

1. **Rollback de API:**
   ```bash
   cd /opt/mednexo && ./deploy.sh --tag sha-<commit_previo_estable>
   ```
2. **Rollback de PWA:** revertir el despliegue estático en Cloudflare Pages / `/srv/mednexo-pwa` al artefacto anterior (`sw.js` y `index.html` usan `no-cache`, ver [pwa-runbook.md](pwa-runbook.md)).
3. **Kill switch inmediato de IA de servidor:** establecer `SERVER_AI_ENABLED=false` y reiniciar `api`; las apps nativas continúan 100 % funcionales offline.
4. **Restore de Postgres:** validar primero con `./restore-postgres.sh --verify-only <backup.dump.enc>` y aplicar con `--yes` solo tras verificación exitosa.
