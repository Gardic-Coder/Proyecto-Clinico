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

# 0. Secretos de ejemplo
step "Secretos de ejemplo y placeholders"
bash "$ROOT/scripts/check-secrets.sh"
ok "sin secretos de ejemplo en el árbol versionado"

# 0b. Supply chain: actions por SHA e imágenes por digest
step "Pins de supply chain"
bash "$ROOT/scripts/security/check-action-pins.sh"
bash "$ROOT/scripts/security/check-image-pins.sh"
ok "actions e imágenes fijadas por SHA/digest"

# 1. Scripts shell y fixtures JSON
step "Scripts shell y fixtures JSON"
for script in "$ROOT"/scripts/*.sh "$ROOT"/scripts/security/*.sh "$ROOT"/infra/deploy/*.sh; do
  [[ -e "$script" ]] || continue
  bash -n "$script"
done
ok "sintaxis bash válida en scripts/*.sh e infra/deploy/*.sh"

if command -v python3 >/dev/null 2>&1; then
  for fixture in "$ROOT"/packages/contracts/fixtures/*.json "$ROOT"/packages/contracts/schemas/*.json; do
    [[ -e "$fixture" ]] || continue
    python3 -m json.tool "$fixture" >/dev/null
  done
  ok "JSON válido en packages/contracts/{fixtures,schemas}/*.json"

  step "Contratos JSON Schema"
  if python3 -c "import jsonschema" >/dev/null 2>&1; then
    python3 "$ROOT/packages/contracts/validate_schemas.py"
    ok "schemas y fixtures de contratos válidos"
  else
    skip "jsonschema no instalado (pip install -r packages/contracts/requirements.txt)"
  fi

  step "RAG: lock, clave pública y documentación"
  python3 "$ROOT/scripts/rag/check.py"
  ok "lock, clave, enlaces y binarios del RAG válidos"
else
  skip "validación JSON (python3 no encontrado)"
fi

# 2. Docker Compose
step "Docker Compose (dev MVP, perfil all y producción VPS)"
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  docker compose --project-directory "$ROOT" -f "$COMPOSE_FILE" config --quiet
  docker compose --project-directory "$ROOT" -f "$COMPOSE_FILE" --profile all config --quiet
  POSTGRES_PASSWORD=check_dummy_pass_1234 JWT_SECRET=check_dummy_secret_32_bytes_min CLOUDFLARE_TUNNEL_TOKEN=check_dummy_token \
    docker compose --project-directory "$ROOT/infra/deploy" -f "$ROOT/infra/deploy/compose.prod.yaml" config --quiet
  docker compose --project-directory "$ROOT" -f "$COMPOSE_FILE" --profile all config --format json \
    | python3 -c '
import json, sys
cfg = json.load(sys.stdin)
services = cfg["services"]
for name in ("ai-ocr", "ai-asr"):
    assert not services[name].get("ports"), f"{name} no debe publicar puertos"
    assert set(services[name].get("networks", {})) == {"ai"}, f"{name} debe vivir solo en la red ai"
for name in ("api", "worker"):
    assert "ai" in services[name].get("networks", {}), f"{name} debe unirse a la red ai"
assert cfg["networks"]["ai"].get("internal") is True, "la red ai debe ser interna"
'
  docker compose --project-directory "$ROOT" -f "$COMPOSE_FILE" -f "$ROOT/infra/compose/compose.bench.yaml" \
    --profile all config --format json | python3 -c '
import json, sys
cfg = json.load(sys.stdin)
for name, port in (("ai-ocr", "8001"), ("ai-asr", "8002")):
    ports = cfg["services"][name].get("ports") or []
    assert len(ports) == 1, f"{name} debe publicar un único puerto en benchmarks"
    assert ports[0].get("host_ip") == "127.0.0.1" and ports[0].get("published") == port, f"{name} debe escuchar solo en loopback"
'
  ok "compose.yaml, compose.prod.yaml y red de IA válidos"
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
