#!/usr/bin/env bash
# Actualiza y verifica el stack MVP de MedNexo en la VPS en 1 comando.
#
# Uso:
#   ./deploy.sh                  # descarga la imagen configurada en IMAGE_TAG (.env) y reinicia
#   ./deploy.sh --tag sha-abc123 # despliega un tag específico (útil para rollback)
#   ./deploy.sh --skip-backup    # omite el backup preventivo previo al deploy
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$DIR/compose.prod.yaml"
ENV_FILE="$DIR/.env"

TAG_OVERRIDE=""
SKIP_BACKUP=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)
      TAG_OVERRIDE="${2:-}"
      shift 2
      ;;
    --skip-backup)
      SKIP_BACKUP=1
      shift
      ;;
    -h|--help)
      sed -n '2,8p' "$0"
      exit 0
      ;;
    *)
      echo "Argumento desconocido: $1" >&2
      exit 1
      ;;
  esac
done

step() { printf '\n\033[36m==> %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1" >&2; exit 1; }

# SEC-23 / #144: reafirma permisos seguros del directorio de despliegue.
# Solo actua como root y si el script existe; nunca sale de $DIR.
if [[ "$(id -u)" -eq 0 && -f "$DIR/harden-permissions.sh" ]]; then
  bash "$DIR/harden-permissions.sh" >/dev/null || true
fi

[[ -f "$ENV_FILE" ]] || fail "No existe $ENV_FILE. Copia .env.prod.example a .env y completa los secretos."

# Cargar variables de .env mediante parser seguro sin ejecutar código (SEC-14 / #135).
# shellcheck source=infra/deploy/lib-safe-env.sh disable=SC1091
. "$DIR/lib-safe-env.sh"
load_safe_env "$ENV_FILE" || fail "Error parseando $ENV_FILE de forma segura."

if [[ -n "$TAG_OVERRIDE" ]]; then
  export IMAGE_TAG="$TAG_OVERRIDE"
fi

# Validar que no se estén usando placeholders ni secretos débiles.
is_placeholder() {
  local value="$1"
  [[ -z "$value" ]] && return 0
  case "$value" in
    REEMPLAZAR*|CAMBIAR*|dev-only-*|mednexo_dev*|dev-internal-token*|changeme*|CHANGEME*) return 0 ;;
  esac
  return 1
}

require_secret() {
  local name="$1" value="$2" min="$3"
  [[ -n "$value" ]] || fail "$name falta en .env."
  ! is_placeholder "$value" || fail "$name usa un valor de ejemplo en .env."
  (( ${#value} >= min )) || fail "$name debe tener al menos $min caracteres."
}

deploy_env="$(printf '%s' "${MEDNEXO_ENV:-production}" | tr '[:upper:]' '[:lower:]')"
case "$deploy_env" in
  dev|development|local) fail "MEDNEXO_ENV no puede ser dev en un despliegue de producción." ;;
  prod|production|stage|staging) ;;
  *) fail "MEDNEXO_ENV inválido: usa production o staging." ;;
esac

require_secret POSTGRES_PASSWORD "${POSTGRES_PASSWORD:-}" 16
require_secret JWT_SECRET "${JWT_SECRET:-}" 32

ai_enabled="$(printf '%s' "${SERVER_AI_ENABLED:-false}" | tr '[:upper:]' '[:lower:]')"
if [[ "$ai_enabled" == "true" ]]; then
  require_secret MAPPING_KEY "${MAPPING_KEY:-}" 64
  [[ "${MAPPING_KEY}" =~ ^[0-9a-fA-F]{64}$ ]] \
    || fail "MAPPING_KEY debe ser hex de 32 bytes (64 caracteres) en .env."
  require_secret AI_TOKEN "${AI_TOKEN:-}" 32
  require_secret MINIO_SECRET_KEY "${MINIO_SECRET_KEY:-}" 16
else
  if [[ -n "${AI_TOKEN:-}" ]]; then
    require_secret AI_TOKEN "${AI_TOKEN:-}" 32
  fi
  if [[ -n "${MINIO_SECRET_KEY:-}" ]]; then
    require_secret MINIO_SECRET_KEY "${MINIO_SECRET_KEY:-}" 16
  fi
fi
if grep -qE '^[[:space:]]*cloudflared:' "$COMPOSE_FILE"; then
  [[ -n "${CLOUDFLARE_TUNNEL_TOKEN:-}" && "$CLOUDFLARE_TUNNEL_TOKEN" != REEMPLAZAR* ]] \
    || fail "CLOUDFLARE_TUNNEL_TOKEN falta o sigue con valor de ejemplo en .env."
fi

# 1. Backup preventivo si Postgres ya está corriendo.
if [[ "$SKIP_BACKUP" -eq 0 ]] && grep -qx "postgres" <<<"$(docker compose -f "$COMPOSE_FILE" ps --status running --services 2>/dev/null)"; then
  step "Backup preventivo de Postgres antes de actualizar"
  "$DIR/backup-postgres.sh"
fi

# 2. Descargar nueva imagen desde GHCR (usa la sesión `docker login ghcr.io` del VPS).
step "Descargando imagen ${API_IMAGE:-ghcr.io/gardic-coder/mednexo-api}:${IMAGE_TAG:-develop}"
docker compose -f "$COMPOSE_FILE" pull api
ok "Imagen actualizada"

# 3. Levantar / recrear contenedores sin tocar volúmenes persistentes.
step "Aplicando despliegue en Docker Compose"
docker compose -f "$COMPOSE_FILE" up -d --remove-orphans

# 4. Esperar a que la API reporte healthy y correr smoke checks.
step "Esperando healthcheck local de la API"
for _ in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

HEALTHZ="$(curl -fsS http://127.0.0.1:8080/healthz || true)"
[[ "$HEALTHZ" == *'"status":"ok"'* ]] || fail "/healthz no respondió ok: $HEALTHZ"
ok "GET /healthz -> ok"

READYZ="$(curl -fsS http://127.0.0.1:8080/readyz || true)"
[[ "$READYZ" == *'"postgres":"ok"'* && "$READYZ" == *'"mode":"mvp"'* ]] \
  || fail "/readyz inesperado: $READYZ"
ok "GET /readyz -> mode=mvp, postgres=ok"

PRIVACY_CODE="$(curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/privacy)"
[[ "$PRIVACY_CODE" == "200" ]] || fail "GET /privacy devolvió HTTP $PRIVACY_CODE"
ok "GET /privacy -> 200 OK"

JOBS_CODE="$(curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/v1/jobs)"
[[ "$JOBS_CODE" == "404" || "$JOBS_CODE" == "401" ]] || fail "GET /v1/jobs devolvió HTTP inesperado $JOBS_CODE"
ok "Rutas clínicas dormidas verificadas (/v1/jobs -> $JOBS_CODE)"

# Smoke check público opcional por HTTPS si PUBLIC_API_URL está configurado.
if [[ -n "${PUBLIC_API_URL:-}" ]]; then
  step "Verificando endpoint público HTTPS (${PUBLIC_API_URL})"
  if PUBLIC_HEALTH="$(curl -fsS --max-time 10 "${PUBLIC_API_URL%/}/healthz" 2>/dev/null)" && [[ "$PUBLIC_HEALTH" == *'"status":"ok"'* ]]; then
    ok "HTTPS público operativo: ${PUBLIC_API_URL%/}/healthz"
  else
    printf '  \033[33m!\033[0m Aviso: %s/healthz aún no responde (revisa el Public Hostname en Cloudflare Tunnel).\n' "${PUBLIC_API_URL%/}"
  fi
fi

# 5. Limpiar imágenes antiguas huérfanas para cuidar el disco de la VPS.
step "Limpiando imágenes huérfanas"
docker image prune -f >/dev/null
ok "Despliegue completado (${IMAGE_TAG:-develop})"
