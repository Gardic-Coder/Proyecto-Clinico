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

command -v docker >/dev/null 2>&1 || fail "docker no está instalado o no está en PATH"
docker compose version >/dev/null 2>&1 || fail "se requiere Docker Compose v2 (docker compose)"
command -v curl >/dev/null 2>&1 || fail "curl no está instalado"

cd "$ROOT"

if [[ ! -f "$ROOT/.env" ]]; then
  cp "$ROOT/.env.example" "$ROOT/.env"
  ok "creado .env desde .env.example"
else
  info "usando .env existente"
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
