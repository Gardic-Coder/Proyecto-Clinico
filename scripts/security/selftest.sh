#!/usr/bin/env bash
# Self-tests de los escáneres: deben detectar un fixture vulnerable/falso.
# Un error de red/herramienta no cuenta como detección.
#
# Uso:
#   scripts/security/selftest.sh [all|pip-audit|gitleaks]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODE="${1:-all}"
# shellcheck source=/dev/null
source "$ROOT/.tools/env.sh" 2>/dev/null || true

selftest_pip_audit() {
  command -v pip-audit >/dev/null 2>&1 || {
    printf '✗ pip-audit no está instalado\n' >&2
    exit 1
  }

  set +e
  pip-audit \
    --requirement "$ROOT/scripts/security/fixtures/vulnerable-requirements.txt" \
    --progress-spinner off >/dev/null 2>&1
  local code=$?
  set -e

  case "$code" in
    0)
      printf '✗ pip-audit no detectó la dependencia vulnerable del fixture\n' >&2
      exit 1
      ;;
    1)
      printf '✓ pip-audit detecta el fixture vulnerable\n'
      ;;
    *)
      printf '✗ pip-audit falló con código %s (error de red o herramienta)\n' "$code" >&2
      exit "$code"
      ;;
  esac
}

selftest_gitleaks() {
  command -v gitleaks >/dev/null 2>&1 || {
    printf '✗ gitleaks no está instalado\n' >&2
    exit 1
  }

  local tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  # Se construye en runtime para no dejar el token falso en el árbol.
  local token_prefix="ghp_"
  local token_body="1a2B3c4D5e6F7g8H9i0J1k2L3m4N5o6P7q8R"
  printf 'github_token = %s%s\n' "$token_prefix" "$token_body" >"$tmp/secret.txt"

  set +e
  gitleaks detect --source "$tmp" --no-git --no-banner >/dev/null 2>&1
  local code=$?
  set -e

  case "$code" in
    0)
      printf '✗ gitleaks no detectó el token falso del self-test\n' >&2
      exit 1
      ;;
    1)
      printf '✓ gitleaks detecta un token falso\n'
      ;;
    *)
      printf '✗ gitleaks falló con código %s\n' "$code" >&2
      exit "$code"
      ;;
  esac
}

case "$MODE" in
  all)
    selftest_pip_audit
    selftest_gitleaks
    ;;
  pip-audit) selftest_pip_audit ;;
  gitleaks) selftest_gitleaks ;;
  *)
    printf 'Uso: %s [all|pip-audit|gitleaks]\n' "$0" >&2
    exit 2
    ;;
esac
