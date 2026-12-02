#!/usr/bin/env bash
# Seed idempotente de usuarios de desarrollo en la API MVP y smoke check básico.
# No requiere jq ni psql (solo curl). No envía ni persiste datos clínicos ni PII de pacientes.
#
# Uso:
#   scripts/seed.sh [API_URL]
#   make seed
set -euo pipefail

API_URL="${1:-${API_URL:-http://127.0.0.1:8080}}"
API_URL="${API_URL%/}"

SEED_EMAIL="${SEED_EMAIL:-medico@mednexo.local}"
SEED_EMAIL_SECONDARY="${SEED_EMAIL_SECONDARY:-estudiante@mednexo.local}"
SEED_PASSWORD="${SEED_PASSWORD:-mednexo-dev-1234}"

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1" >&2; exit 1; }

# Extrae el valor string de una clave JSON simple sin depender de jq.
extract_json_string() {
  local json="$1" key="$2"
  printf '%s' "$json" | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

http_request() {
  local method="$1" url="$2" body="${3:-}" token="${4:-}"
  local args=(-sS -w $'\n%{http_code}' -X "$method")
  if [[ -n "$token" ]]; then
    args+=(-H "Authorization: Bearer $token")
  fi
  if [[ -n "$body" ]]; then
    args+=(-H "Content-Type: application/json" -d "$body")
  fi
  curl "${args[@]}" "$url"
}

seed_user() {
  local email="$1" password="$2"
  local payload="{\"email\":\"$email\",\"password\":\"$password\"}"

  local resp code body
  resp="$(http_request POST "$API_URL/v1/auth/register" "$payload")" || fail "no se pudo conectar a $API_URL"
  code="${resp##*$'\n'}"
  body="${resp%$'\n'*}"

  case "$code" in
    201)
      ok "usuario creado: $email"
      ;;
    409)
      ok "usuario ya existente (idempotente): $email"
      ;;
    *)
      fail "registro de $email devolvió HTTP $code: $body"
      ;;
  esac

  resp="$(http_request POST "$API_URL/v1/auth/login" "$payload")" || fail "login falló para $email"
  code="${resp##*$'\n'}"
  body="${resp%$'\n'*}"
  [[ "$code" == "200" ]] || fail "login de $email devolvió HTTP $code: $body"

  local token
  token="$(extract_json_string "$body" "access_token")"
  [[ -n "$token" ]] || fail "sin access_token en respuesta de login para $email"

  resp="$(http_request GET "$API_URL/v1/me" "" "$token")" || fail "/v1/me falló para $email"
  code="${resp##*$'\n'}"
  [[ "$code" == "200" ]] || fail "/v1/me de $email devolvió HTTP $code"

  LAST_TOKEN="$token"
}

echo "== Seed y smoke check MVP ($API_URL) =="

# 1. Health y Ready
health_code="$(curl -sS -o /dev/null -w '%{http_code}' "$API_URL/healthz" || echo "000")"
[[ "$health_code" == "200" ]] || fail "/healthz devolvió HTTP $health_code"
ok "/healthz OK"

ready_resp="$(http_request GET "$API_URL/readyz")" || fail "/readyz no responde"
ready_code="${ready_resp##*$'\n'}"
ready_body="${ready_resp%$'\n'*}"
[[ "$ready_code" == "200" ]] || fail "/readyz devolvió HTTP $ready_code: $ready_body"
ok "/readyz OK"

# 2. Usuarios de desarrollo (idempotentes)
LAST_TOKEN=""
seed_user "$SEED_EMAIL" "$SEED_PASSWORD"
PRIMARY_TOKEN="$LAST_TOKEN"
if [[ -n "$SEED_EMAIL_SECONDARY" && "$SEED_EMAIL_SECONDARY" != "$SEED_EMAIL" ]]; then
  seed_user "$SEED_EMAIL_SECONDARY" "$SEED_PASSWORD"
fi

# 3. Capacidades y frontera MVP sin datos clínicos
cap_resp="$(http_request GET "$API_URL/v1/capabilities" "" "$PRIMARY_TOKEN")" || fail "/v1/capabilities falló"
cap_code="${cap_resp##*$'\n'}"
[[ "$cap_code" == "200" ]] || fail "/v1/capabilities devolvió HTTP $cap_code"
ok "/v1/capabilities OK"

if printf '%s' "$ready_body" | grep -Eq '"mode"[[:space:]]*:[[:space:]]*"mvp"'; then
  jobs_code="$(curl -sS -o /dev/null -w '%{http_code}' -X POST -H "Authorization: Bearer $PRIMARY_TOKEN" "$API_URL/v1/jobs" || echo "000")"
  [[ "$jobs_code" == "404" ]] || fail "en modo MVP POST /v1/jobs debe devolver 404, devolvió $jobs_code"
  ok "frontera MVP verificada (POST /v1/jobs -> 404)"
fi

echo "Seed completado."
