#!/usr/bin/env bash
# Ejecuta todos los controles de supply chain en local.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
bash "$ROOT/scripts/security/install-tools.sh" all
# shellcheck source=/dev/null
source "$ROOT/.tools/env.sh"

bash "$ROOT/scripts/security/check-action-pins.sh"
bash "$ROOT/scripts/security/check-image-pins.sh"
(cd "$ROOT/services/ai" && python3 -m app.core.models check)

bash "$ROOT/scripts/security/scan-secrets.sh"
bash "$ROOT/scripts/security/scan-fs.sh"
bash "$ROOT/scripts/security/scan-python.sh"
bash "$ROOT/scripts/security/scan-go.sh"
