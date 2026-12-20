#!/usr/bin/env bash
# Audita dependencias Go (govulncheck) y código (gosec).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/.tools/env.sh" 2>/dev/null || true

command -v govulncheck >/dev/null 2>&1 || {
  printf '✗ govulncheck no está instalado; ejecuta scripts/security/install-tools.sh go\n' >&2
  exit 1
}
command -v gosec >/dev/null 2>&1 || {
  printf '✗ gosec no está instalado; ejecuta scripts/security/install-tools.sh go\n' >&2
  exit 1
}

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
  command -v go
}

GO_BIN="$(resolve_go)"
GO_DIR="$(dirname "$GO_BIN")"
export PATH="$GO_DIR:$PATH"
cd "$ROOT/apps/api"

printf '==> go mod verify\n'
"$GO_BIN" mod verify
printf '==> go mod tidy -diff\n'
"$GO_BIN" mod tidy -diff

printf '==> govulncheck\n'
govulncheck ./...

printf '==> gosec\n'
gosec -quiet -severity medium -confidence medium ./...
