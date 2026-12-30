# Matriz de conexiones internas, TLS y autenticación (#137 / SEC-16)

## 1. Matriz de servicios y requisitos obligatorios fuera de `dev`

| Origen | Destino | Red Docker | TLS obligatorio (`staging`/`production`) | Autenticación | Validación fail-fast (`config.Load`) |
|---|---|---|---|---|---|
| `cloudflared` / Caddy | `api:8080` | `internal` | TLS en borde (Cloudflare / Caddy) | `TRUSTED_PROXIES` estricto | Rechaza CIDR/IP inválida |
| `api` / `worker` | `postgres:5432` | `db_internal` (`internal: true`) | `sslmode=require`, `verify-ca` o `verify-full` | `POSTGRES_PASSWORD_FILE` (Docker secret) | Rechaza `sslmode=disable`, vacío o credenciales de ejemplo |
| `api` / `worker` | `redis:6379` | `db_internal` (`internal: true`) | `REDIS_TLS=true` (TLS >= 1.2) | `REDIS_PASSWORD_FILE` (>= 16 bytes) + `--requirepass` | Rechaza arranque si falta contraseña o TLS=false |
| `api` / `worker` | `s3:8333` (SeaweedFS) | `db_internal` (`internal: true`) | `S3_USE_SSL=true` (HTTPS / SigV4) | `S3_ACCESS_KEY` + `S3_SECRET_KEY_FILE` | Rechaza arranque si `S3_USE_SSL=false` o secreto débil |
| `api` / `worker` | `ai-ocr` / `ai-asr` | `ai` (`internal: true`, sin egress) | Red aislada sin egress | `AI_TOKEN_FILE` (>= 32 bytes, header `X-Internal-Token`) | Rechaza arranque si `AI_TOKEN` < 32 bytes o débil |
| `api` (Egress TEE) | OpenRouter TEE | Salida controlada | `https://` obligatorio (TLS 1.2+) | `OPENROUTER_API_KEY_FILE`, `allow_fallbacks: false` | `Config.ValidateTEEEgressURL` exige allowlist (`TEE_EGRESS_ALLOWLIST`) |

## 2. Segmentación de red (`internal: true`)

- `db_internal` (`internal: true`): aísla `postgres`, `redis` y `s3` sin ruta a internet; impide exfiltración directa si un contenedor de base de datos o cola resulta comprometido.
- `ai` (`internal: true`): aísla los contenedores `ai-ocr` y `ai-asr` sin egress externo.
- Ningún servicio interno publica puertos al host en producción (`compose.prod.yaml`), salvo `127.0.0.1:8080` en loopback para smoke checks locales.

## 3. Secretos mediante Docker Secrets (`*_FILE`)

En producción se despliega con el override `infra/deploy/compose.secrets.override.yaml`:
```bash
docker compose -f infra/deploy/compose.prod.yaml -f infra/deploy/compose.secrets.override.yaml up -d
```
`config.Load()` soporta `JWT_SECRET_FILE`, `JWT_SECRET_PREVIOUS_FILE`, `MAPPING_KEY_FILE`, `POSTGRES_URL_FILE`, `REDIS_PASSWORD_FILE`, `S3_SECRET_KEY_FILE`, `AI_TOKEN_FILE` y `READYZ_TOKEN_FILE`, evitando secretos en texto plano en `docker inspect`.

## 4. Política de Egress TEE / OpenRouter

- Solo se permiten destinos HTTPS listados en `TEE_EGRESS_ALLOWLIST` (por defecto `openrouter.ai,api.openrouter.ai`).
- Todas las llamadas al proveedor TEE fuerzan `allow_fallbacks: false` y `data_collection: "deny"`.
- Prohibido registrar prompts, respuestas clínicas o claves API en `slog`, telemetría o auditoría.

## 5. Certificados internos y rotación

- **Postgres:** montar `server.crt` + `server.key` (`0600`) en el volumen de Postgres con `ssl = on`, y la CA interna en `api` para usar `sslmode=verify-full&sslrootcert=/run/certs/ca.crt`.
- **Redis:** habilitar `--tls-port 6379 --port 0 --tls-cert-file ... --tls-key-file ... --tls-ca-cert-file ... --requirepass ...`.
- **SeaweedFS S3:** terminar TLS con `-s3.cert.file` / `-s3.key.file` o proxy TLS interno en `db_internal`.
- **Verificación:** `redis-cli ping` sin contraseña devuelve `NOAUTH Authentication required`, y `go test ./internal/config/...` verifica todas las guardas fail-fast de TLS y autenticación.
