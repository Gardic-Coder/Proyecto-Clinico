#!/usr/bin/env bash
# Escanea secretos con gitleaks (árbol actual, sin historial).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/.tools/env.sh" 2>/dev/null || true

command -v gitleaks >/dev/null 2>&1 || {
  printf '✗ gitleaks no está instalado; ejecuta scripts/security/install-tools.sh secrets\n' >&2
  exit 1
}

printf '==> gitleaks (árbol actual)\n'
gitleaks detect \
  --source "$ROOT" \
  --no-git \
  --config "$ROOT/.gitleaks.toml" \
  --redact \
  --no-banner \
  --exit-code 1
