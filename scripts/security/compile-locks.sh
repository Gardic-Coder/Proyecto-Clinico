#!/usr/bin/env bash
# Regenera requirements.lock y requirements-dev.lock con hashes.
#
# Usa Python 3.13 (la misma versión que CI y la imagen) para que la resolución
# sea reproducible. Requiere Docker.
#
# Uso:
#   scripts/security/compile-locks.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
AI_DIR="$ROOT/services/ai"
PYTHON_IMAGE="python:3.13-slim@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7"
PIP_TOOLS="pip-tools==7.7.0"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

docker run --rm \
  -v "$AI_DIR:/src:ro" \
  -v "$TMP_DIR:/out" \
  -w /src "$PYTHON_IMAGE" \
  bash -lc "
    set -euo pipefail
    python -m pip install --no-cache-dir --quiet '$PIP_TOOLS'
    pip-compile --quiet --generate-hashes --allow-unsafe --no-strip-extras \
      --output-file /out/requirements.lock requirements.txt
    pip-compile --quiet --generate-hashes --allow-unsafe --no-strip-extras \
      --output-file /out/requirements-dev.lock requirements-dev.txt
  "

cp "$TMP_DIR/requirements.lock" "$AI_DIR/requirements.lock"
cp "$TMP_DIR/requirements-dev.lock" "$AI_DIR/requirements-dev.lock"

# Compilar también lockfiles de bench/ y scripts/rag/ (SEC-20 / #141)
for SUBDIR in "bench" "scripts/rag"; do
  SRC_DIR="$ROOT/$SUBDIR"
  if [ -f "$SRC_DIR/requirements.txt" ]; then
    docker run --rm \
      -v "$SRC_DIR:/src:ro" \
      -v "$TMP_DIR:/out" \
      -w /src "$PYTHON_IMAGE" \
      bash -lc "
        set -euo pipefail
        python -m pip install --no-cache-dir --quiet '$PIP_TOOLS'
        pip-compile --quiet --generate-hashes --allow-unsafe --no-strip-extras \
          --output-file /out/requirements.lock requirements.txt
      "
    cp "$TMP_DIR/requirements.lock" "$SRC_DIR/requirements.lock"
  fi
done

printf '✓ Lockfiles regenerados con hashes (services/ai, bench, scripts/rag).\n'
