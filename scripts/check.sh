#!/usr/bin/env bash
# Ejecuta en local los checks base de CI disponibles en la máquina.
#
# Uso:
#   scripts/check.sh
#   make check
#   CHECK_SKIP_FLUTTER=1 make check
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="$ROOT/infra/compose/compose.yaml"

step() { printf '\n\033[36m==> %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
skip() { printf '  \033[33m-\033[0m %s (omitido)\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1" >&2; exit 1; }

resolve_go() {
  if [[ -n "${GO:-}" ]] && command -v "$GO" >/dev/null 2>&1; then
    command -v "$GO"
    return
  fi
  if command -v go1.27.4 >/dev/null 2>&1; then
    command -v go1.27.4
    return
  fi
  if [[ -x "${HOME:-}/sdk/go1.27.4/bin/go" ]]; then
    printf '%s\n' "$HOME/sdk/go1.27.4/bin/go"
    return
  fi
  if command -v go >/dev/null 2>&1; then
    command -v go
    return
  fi
  return 1
}

resolve_flutter() {
  if [[ -n "${FLUTTER:-}" ]] && command -v "$FLUTTER" >/dev/null 2>&1; then
    command -v "$FLUTTER"
    return
  fi
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter
    return
  fi
  if [[ -x "${HOME:-}/development/flutter/bin/flutter" ]]; then
    printf '%s\n' "$HOME/development/flutter/bin/flutter"
    return
  fi
  return 1
}

# 1. Scripts shell y fixtures JSON
step "Scripts shell y fixtures JSON"
for script in "$ROOT"/scripts/*.sh; do
  bash -n "$script"
done
ok "sintaxis bash válida en scripts/*.sh"

if command -v python3 >/dev/null 2>&1; then
  for fixture in "$ROOT"/packages/contracts/fixtures/*.json "$ROOT"/packages/contracts/schemas/*.json; do
    [[ -e "$fixture" ]] || continue
    python3 -m json.tool "$fixture" >/dev/null
  done
  ok "JSON válido en packages/contracts/{fixtures,schemas}/*.json"
else
  skip "validación JSON (python3 no encontrado)"
fi

# 2. Docker Compose
step "Docker Compose (MVP y perfil all)"
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  docker compose --project-directory "$ROOT" -f "$COMPOSE_FILE" config --quiet
  docker compose --project-directory "$ROOT" -f "$COMPOSE_FILE" --profile all config --quiet
  ok "compose.yaml válido en modo MVP y --profile all"
else
  skip "docker compose no disponible en este entorno"
fi

# 3. API Go
step "API Go (vet + test -race)"
if GO_BIN="$(resolve_go)"; then
  (cd "$ROOT/apps/api" && "$GO_BIN" vet ./... && "$GO_BIN" test -race ./...)
  ok "API Go verde ($("$GO_BIN" version))"
else
  fail "Go no está instalado"
fi

# 4. Servicio IA (opcional si ruff/pytest están instalados en el host)
step "Servicio IA (ruff + pytest)"
if [[ "${CHECK_SKIP_AI:-0}" == "1" ]]; then
  skip "Servicio IA (CHECK_SKIP_AI=1)"
elif command -v ruff >/dev/null 2>&1 && python3 -c "import pytest" >/dev/null 2>&1; then
  (cd "$ROOT/services/ai" && ruff check app tests && python3 -m pytest -q)
  ok "Servicio IA verde"
else
  skip "Servicio IA (instala services/ai/requirements-dev.txt o valida en CI)"
fi

# 5. App Flutter (opcional si flutter está instalado en el host)
step "App Flutter (analyze + test)"
if [[ "${CHECK_SKIP_FLUTTER:-0}" == "1" ]]; then
  skip "App Flutter (CHECK_SKIP_FLUTTER=1)"
elif FLUTTER_BIN="$(resolve_flutter)"; then
  (cd "$ROOT/apps/mobile" && "$FLUTTER_BIN" analyze && "$FLUTTER_BIN" test)
  ok "App Flutter verde"
else
  skip "App Flutter (flutter no encontrado; se valida en CI)"
fi

printf '\n\033[32mChecks completados.\033[0m\n'
