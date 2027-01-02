#!/usr/bin/env bash
# Audita dependencias Python y código con pip-audit + bandit.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/.tools/env.sh" 2>/dev/null || true

command -v pip-audit >/dev/null 2>&1 || {
  printf '✗ pip-audit no está instalado; ejecuta scripts/security/install-tools.sh python\n' >&2
  exit 1
}
command -v bandit >/dev/null 2>&1 || {
  printf '✗ bandit no está instalado; ejecuta scripts/security/install-tools.sh python\n' >&2
  exit 1
}

printf '==> pip-audit (lock de producción)\n'
# Pillow 13.0.0 es la última versión publicada en PyPI; aún no hay fix para CVE-2026-137940.
# Quitar este ignore cuando se publique una versión corregida.
pip-audit \
  --requirement "$ROOT/services/ai/requirements.lock" \
  --ignore-vuln CVE-2026-137940 \
  --progress-spinner off

printf '==> bandit (app de IA)\n'
cd "$ROOT/services/ai"
bandit -c .bandit -r app -ll

printf '==> self-test: pip-audit debe detectar una dependencia vulnerable\n'
bash "$ROOT/scripts/security/selftest.sh" pip-audit
