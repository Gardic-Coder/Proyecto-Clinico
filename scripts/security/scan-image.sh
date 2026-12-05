#!/usr/bin/env bash
# Escanea una imagen con trivy. Uso: scan-image.sh <imagen:tag|imagen@digest>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/.tools/env.sh" 2>/dev/null || true

IMAGE="${1:-}"
[[ -n "$IMAGE" ]] || {
  printf 'Uso: %s <imagen:tag|imagen@digest>\n' "$0" >&2
  exit 2
}

command -v trivy >/dev/null 2>&1 || {
  printf '✗ trivy no está instalado; ejecuta scripts/security/install-tools.sh fs\n' >&2
  exit 1
}

printf '==> trivy image %s\n' "$IMAGE"
trivy image \
  --scanners vuln \
  --severity HIGH,CRITICAL \
  --ignore-unfixed \
  --exit-code 1 \
  --no-progress \
  "$IMAGE"
