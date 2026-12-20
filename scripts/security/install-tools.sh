#!/usr/bin/env bash
# Instala las herramientas de seguridad en .tools/ con versiones y checksums
# fijados. En CI se añaden al PATH vía $GITHUB_PATH.
#
# Uso:
#   scripts/security/install-tools.sh              # todo
#   scripts/security/install-tools.sh secrets,fs   # solo gitleaks y trivy
#   scripts/security/install-tools.sh python       # pip-audit + bandit
#   scripts/security/install-tools.sh go           # govulncheck + gosec
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/scripts/security/versions.env"

ONLY="${1:-all}"
TOOLS_DIR="${TOOLS_DIR:-$ROOT/.tools}"
BIN_DIR="$TOOLS_DIR/bin"
GO_BIN_DIR="$TOOLS_DIR/go-bin"
PY_VENV="$TOOLS_DIR/py"

mkdir -p "$BIN_DIR" "$GO_BIN_DIR"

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

want() {
  [[ "$ONLY" == "all" || ",$ONLY," == *",$1,"* ]]
}

case "$(uname -m)" in
  x86_64 | amd64)
    GITLEAKS_ASSET="linux_x64"
    GITLEAKS_SHA="$GITLEAKS_LINUX_X64_SHA256"
    TRIVY_ASSET="Linux-64bit"
    TRIVY_SHA="$TRIVY_LINUX_AMD64_SHA256"
    ;;
  aarch64 | arm64)
    GITLEAKS_ASSET="linux_arm64"
    GITLEAKS_SHA="$GITLEAKS_LINUX_ARM64_SHA256"
    TRIVY_ASSET="Linux-ARM64"
    TRIVY_SHA="$TRIVY_LINUX_ARM64_SHA256"
    ;;
  *)
    printf '✗ Arquitectura no soportada: %s\n' "$(uname -m)" >&2
    exit 1
    ;;
esac

download_and_verify() {
  local url="$1" expected="$2" output="$3"
  curl -fsSL --proto '=https' --tlsv1.2 --retry 2 -o "$output" "$url"
  printf '%s  %s\n' "$expected" "$output" | sha256sum -c - >/dev/null
}

install_gitleaks() {
  [[ -x "$BIN_DIR/gitleaks" ]] && return
  local tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  local asset="gitleaks_${GITLEAKS_VERSION}_${GITLEAKS_ASSET}.tar.gz"
  download_and_verify \
    "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/${asset}" \
    "$GITLEAKS_SHA" "$tmp/gitleaks.tar.gz"
  tar -xzf "$tmp/gitleaks.tar.gz" -C "$BIN_DIR" gitleaks
  chmod +x "$BIN_DIR/gitleaks"
  printf '✓ gitleaks %s\n' "$GITLEAKS_VERSION"
}

install_trivy() {
  [[ -x "$BIN_DIR/trivy" ]] && return
  local tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  local asset="trivy_${TRIVY_VERSION}_${TRIVY_ASSET}.tar.gz"
  download_and_verify \
    "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/${asset}" \
    "$TRIVY_SHA" "$tmp/trivy.tar.gz"
  tar -xzf "$tmp/trivy.tar.gz" -C "$BIN_DIR" trivy
  chmod +x "$BIN_DIR/trivy"
  printf '✓ trivy %s\n' "$TRIVY_VERSION"
}

install_python() {
  if [[ -x "$PY_VENV/bin/pip-audit" && -x "$PY_VENV/bin/bandit" ]]; then
    return
  fi
  python3 -m venv "$PY_VENV"
  "$PY_VENV/bin/python" -m pip install --quiet --require-hashes --no-deps \
    -r "$ROOT/scripts/security/requirements-tools.lock"
  printf '✓ pip-audit + bandit\n'
}

install_go() {
  if [[ -x "$GO_BIN_DIR/govulncheck" && -x "$GO_BIN_DIR/gosec" ]]; then
    return
  fi
  local go_bin
  go_bin="$(resolve_go)" || {
    printf '✗ Go no está instalado; no se pueden instalar govulncheck/gosec\n' >&2
    exit 1
  }
  GOBIN="$GO_BIN_DIR" "$go_bin" install "golang.org/x/vuln/cmd/govulncheck@${GOVULNCHECK_VERSION}"
  GOBIN="$GO_BIN_DIR" "$go_bin" install "github.com/securego/gosec/v2/cmd/gosec@${GOSEC_VERSION}"
  printf '✓ govulncheck %s + gosec %s\n' "$GOVULNCHECK_VERSION" "$GOSEC_VERSION"
}

if want secrets; then
  install_gitleaks
fi
if want fs; then
  install_trivy
fi
if want python; then
  install_python
fi
if want go; then
  install_go
fi

cat >"$TOOLS_DIR/env.sh" <<EOF
export PATH="$BIN_DIR:$GO_BIN_DIR:$PY_VENV/bin:\$PATH"
EOF

if [[ -n "${GITHUB_PATH:-}" ]]; then
  printf '%s\n' "$BIN_DIR" "$GO_BIN_DIR" "$PY_VENV/bin" >>"$GITHUB_PATH"
fi
