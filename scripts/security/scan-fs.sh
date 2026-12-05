#!/usr/bin/env bash
# Escanea dependencias, Dockerfiles y Compose con trivy.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/.tools/env.sh" 2>/dev/null || true

command -v trivy >/dev/null 2>&1 || {
  printf '✗ trivy no está instalado; ejecuta scripts/security/install-tools.sh fs\n' >&2
  exit 1
}

printf '==> trivy fs (vuln + misconfig)\n'
trivy fs \
  --scanners vuln,misconfig \
  --severity HIGH,CRITICAL \
  --ignore-unfixed \
  --exit-code 1 \
  --no-progress \
  --skip-dirs .git \
  --skip-dirs .tools \
  --skip-dirs infra/models \
  --skip-dirs services/ai/.venv \
  --skip-dirs scripts/security/fixtures \
  "$ROOT"
