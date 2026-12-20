#!/usr/bin/env bash
# Falla si quedan secretos de ejemplo en archivos versionados.
#
# Los valores de ejemplo solo se permiten en plantillas *.example y en la
# documentación de despliegue. Los tests y el propio validador de configuración
# se excluyen porque contienen esos literales a propósito.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

EXCLUDES=(
  ':(exclude)*.example'
  ':(exclude)docs/**'
  ':(exclude)**/*_test.go'
  ':(exclude)services/ai/tests/**'
  ':(exclude)scripts/dev.sh'
  ':(exclude)scripts/check-secrets.sh'
  ':(exclude)infra/deploy/deploy.sh'
  ':(exclude)apps/api/internal/config/config.go'
)

fail=0

check_absent() {
  local pattern="$1"
  local hits
  hits="$(git grep -n -I --fixed-strings -- "$pattern" -- . "${EXCLUDES[@]}" 2>/dev/null || true)"
  if [[ -n "$hits" ]]; then
    printf '✗ Se encontró el secreto de ejemplo %q:\n%s\n' "$pattern" "$hits" >&2
    fail=1
  fi
}

check_absent 'dev-only-change-me-please-32-bytes-min'
check_absent 'dev-internal-token'
check_absent 'mednexo_dev_secret'
check_absent 'mednexo_dev'

# Los placeholders solo pueden vivir en plantillas *.example y documentación.
placeholder_hits="$(git grep -n -I -E 'CAMBIAR_[A-Z_]+|REEMPLAZAR_[A-Z_]+' -- . \
  ':(exclude)*.example' \
  ':(exclude)docs/**' \
  ':(exclude)**/*_test.go' \
  ':(exclude)services/ai/tests/**' \
  ':(exclude)scripts/dev.sh' \
  ':(exclude)scripts/check-secrets.sh' \
  ':(exclude)infra/deploy/deploy.sh' \
  ':(exclude)infra/compose/compose.yaml' 2>/dev/null || true)"
if [[ -n "$placeholder_hits" ]]; then
  printf '✗ Placeholders CAMBIAR_/REEMPLAZAR_ fuera de ejemplos/documentación:\n%s\n' "$placeholder_hits" >&2
  fail=1
fi

if (( fail )); then
  exit 1
fi
printf '✓ No hay secretos de ejemplo ni placeholders fuera de ejemplos/documentación.\n'
