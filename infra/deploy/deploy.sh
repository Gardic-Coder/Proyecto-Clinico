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

# Cargar variables de .env de forma segura para validaciones previas.
set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a

if [[ -n "$TAG_OVERRIDE" ]]; then
  export IMAGE_TAG="$TAG_OVERRIDE"
fi

# Validar que no se estén usando placeholders ni secretos débiles.
[[ -n "${POSTGRES_PASSWORD:-}" && "$POSTGRES_PASSWORD" != REEMPLAZAR* && "${#POSTGRES_PASSWORD}" -ge 16 ]] \
  || fail "POSTGRES_PASSWORD inválido o de ejemplo en .env (mínimo 16 caracteres)."
[[ -n "${JWT_SECRET:-}" && "$JWT_SECRET" != REEMPLAZAR* && "${#JWT_SECRET}" -ge 32 ]] \
  || fail "JWT_SECRET inválido o de ejemplo en .env (mínimo 32 caracteres)."
if grep -qE '^[[:space:]]*cloudflared:' "$COMPOSE_FILE"; then
  [[ -n "${CLOUDFLARE_TUNNEL_TOKEN:-}" && "$CLOUDFLARE_TUNNEL_TOKEN" != REEMPLAZAR* ]] \
    || fail "CLOUDFLARE_TUNNEL_TOKEN falta o sigue con valor de ejemplo en .env."
fi

# 1. Backup preventivo si Postgres ya está corriendo.
if [[ "$SKIP_BACKUP" -eq 0 ]] && docker compose -f "$COMPOSE_FILE" ps --status running --services 2>/dev/null | grep -qx "postgres"; then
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
