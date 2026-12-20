#!/usr/bin/env bash
# Levanta el entorno de desarrollo MVP de MedNexo con un solo comando:
#   1. Crea .env desde .env.example si aún no existe.
#   2. Levanta Postgres + API Go en modo MVP (SERVER_AI_ENABLED=false, ~640 MB RAM).
#   3. Espera hasta que /readyz responda 200 OK.
#   4. Ejecuta el seed idempotente de usuarios y smoke check MVP.
#
# Uso:
#   scripts/dev.sh
#   make dev
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="$ROOT/infra/compose/compose.yaml"
API_URL="${API_URL:-http://127.0.0.1:8080}"
READY_TIMEOUT="${READY_TIMEOUT:-60}"

info() { printf '\033[36m[dev]\033[0m %s\n' "$1"; }
ok()   { printf '\033[32m[ok]\033[0m  %s\n' "$1"; }
fail() { printf '\033[31m[err]\033[0m %s\n' "$1" >&2; exit 1; }

gen_hex() {
  local bytes="$1"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$bytes"
  else
    od -An -N "$bytes" -tx1 /dev/urandom | tr -d ' \n'
  fi
}

command -v docker >/dev/null 2>&1 || fail "docker no está instalado o no está en PATH"
docker compose version >/dev/null 2>&1 || fail "se requiere Docker Compose v2 (docker compose)"
command -v curl >/dev/null 2>&1 || fail "curl no está instalado"

cd "$ROOT"

ENV_FILE="$ROOT/.env"

if [[ ! -f "$ENV_FILE" ]]; then
  cp "$ROOT/.env.example" "$ENV_FILE"
  postgres_password="$(gen_hex 16)"
  jwt_secret="$(gen_hex 32)"
  mapping_key="$(gen_hex 32)"
  minio_secret="$(gen_hex 16)"
  ai_token="$(gen_hex 32)"
  sed -i \
    -e "s|CAMBIAR_POSTGRES_PASSWORD|${postgres_password}|g" \
    -e "s|CAMBIAR_JWT_SECRET|${jwt_secret}|g" \
    -e "s|CAMBIAR_MINIO_SECRET_KEY|${minio_secret}|g" \
    -e "s|^MAPPING_KEY=.*|MAPPING_KEY=${mapping_key}|" \
    -e "s|^AI_TOKEN=.*|AI_TOKEN=${ai_token}|" \
    "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  ok "creado .env desde .env.example con secretos de desarrollo aleatorios"
else
  info "usando .env existente"
  if grep -qE '^[[:space:]]*[A-Z0-9_]+=.*(CAMBIAR_|dev-only-change-me|dev-internal-token|mednexo_dev)' "$ENV_FILE"; then
    fail "tu .env contiene secretos de ejemplo. Edita .env con valores reales o bórralo y vuelve a ejecutar 'make dev' (esto invalida sesiones y mappings existentes)."
  fi
  if ! grep -qE '^MEDNEXO_ENV=' "$ENV_FILE"; then
    printf '\nMEDNEXO_ENV=dev\n' >>"$ENV_FILE"
    info "añadido MEDNEXO_ENV=dev a .env"
  elif ! grep -qE '^MEDNEXO_ENV=(dev|development|local)$' "$ENV_FILE"; then
    fail "MEDNEXO_ENV debe ser dev en .env para ejecutar 'make dev'."
  fi
  # El servicio de IA exige >=32 bytes; regenera tokens viejos o de ejemplo.
  ai_token_current="$(sed -n 's/^AI_TOKEN=//p' "$ENV_FILE" | head -n 1)"
  if [[ ${#ai_token_current} -lt 32 ]]; then
    ai_token="$(gen_hex 32)"
    if grep -qE '^AI_TOKEN=' "$ENV_FILE"; then
      sed -i "s|^AI_TOKEN=.*|AI_TOKEN=${ai_token}|" "$ENV_FILE"
    else
      printf '\nAI_TOKEN=%s\n' "$ai_token" >>"$ENV_FILE"
    fi
    info "AI_TOKEN regenerado con al menos 32 bytes en .env"
  fi
fi

info "levantando stack MVP (postgres + api, SERVER_AI_ENABLED=false)…"
SERVER_AI_ENABLED=false docker compose --project-directory "$ROOT" -f "$COMPOSE_FILE" up -d --build

info "esperando a que $API_URL/readyz responda 200 (máx. ${READY_TIMEOUT}s)…"
deadline=$((SECONDS + READY_TIMEOUT))
ready=false
while (( SECONDS < deadline )); do
  code="$(curl -sS -o /dev/null -w '%{http_code}' "$API_URL/readyz" 2>/dev/null || echo "000")"
  if [[ "$code" == "200" ]]; then
    ready=true
    break
  fi
  sleep 1
done

if [[ "$ready" != "true" ]]; then
  fail "la API no quedó lista en ${READY_TIMEOUT}s. Revisa los logs con: make logs"
fi
ok "API lista en $API_URL"

bash "$ROOT/scripts/seed.sh" "$API_URL"

cat <<EOF

Entorno de desarrollo MVP listo:
  API:         $API_URL
  Health:      $API_URL/healthz
  Ready:       $API_URL/readyz
  Usuario dev: ${SEED_EMAIL:-medico@mednexo.local} / ${SEED_PASSWORD:-mednexo-dev-1234}
  Fixture app: packages/contracts/fixtures/dev-seed.json (solo debug/tests, nunca servidor)

Comandos útiles:
  make check   # corre lint, tests y validaciones locales
  make logs    # ver logs en vivo
  make down    # detener contenedores
EOF
