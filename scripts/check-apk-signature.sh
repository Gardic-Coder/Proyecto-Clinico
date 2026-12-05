#!/usr/bin/env bash
# Verifica la firma de un APK y compara el SHA-256 del certificado (#125, SEC-04).
#
# Uso:
#   scripts/check-apk-signature.sh <apk> [sha256-esperado]
#
# - Sin sha256 esperado imprime el digest del firmante (útil para configurar
#   ANDROID_CERT_SHA256).
# - En CI siempre se pasa el esperado y el script falla si no coincide, si el
#   APK no está firmado o si hay más de un firmante.
set -euo pipefail

APK="${1:-}"
EXPECTED="${2:-}"

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1" >&2; exit 1; }
skip() { printf '  \033[33m-\033[0m %s\n' "$1"; }

if [[ -z "$APK" || ! -f "$APK" ]]; then
  echo "uso: $0 <ruta-al-apk> [sha256-esperado]" >&2
  exit 2
fi

find_apksigner() {
  if command -v apksigner >/dev/null 2>&1; then
    command -v apksigner
    return 0
  fi

  local sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
  [[ -n "$sdk" && -d "$sdk/build-tools" ]] || return 1

  local candidate
  candidate="$(find "$sdk/build-tools" -maxdepth 3 -type f -name apksigner 2>/dev/null \
    | sort -V | tail -n 1 || true)"
  [[ -n "$candidate" ]] || return 1
  printf '%s\n' "$candidate"
}

APKSIGNER="$(find_apksigner || true)"
if [[ -z "$APKSIGNER" ]]; then
  # En release no se permite omitir la verificación de firma.
  fail "apksigner no encontrado; instala Android build-tools y define ANDROID_SDK_ROOT"
fi

CERTS_FILE="$(mktemp)"
trap 'rm -f "$CERTS_FILE"' EXIT

if ! "$APKSIGNER" verify --print-certs "$APK" >"$CERTS_FILE" 2>&1; then
  cat "$CERTS_FILE" >&2
  fail "el APK no tiene una firma válida: $APK"
fi

DIGESTS="$(grep -Ei 'SHA-256 digest:' "$CERTS_FILE" 2>/dev/null \
  | sed -E 's/.*SHA-256 digest:[[:space:]]*//' \
  | tr -d ':\r\n ' \
  | tr '[:upper:]' '[:lower:]' \
  | sort -u || true)"
DIGEST_COUNT="$(printf '%s\n' "$DIGESTS" | sed '/^$/d' | wc -l | tr -d ' ' || true)"
DIGEST_COUNT="${DIGEST_COUNT:-0}"
if [[ "$DIGEST_COUNT" -ne 1 ]]; then
  cat "$CERTS_FILE" >&2
  fail "se esperaba exactamente un certificado de firma, encontrados: $DIGEST_COUNT"
fi

ACTUAL="$(printf '%s\n' "$DIGESTS" | sed '/^$/d' | head -n 1)"

if [[ ! "$ACTUAL" =~ ^[0-9a-f]{64}$ ]]; then
  cat "$CERTS_FILE" >&2
  fail "no se pudo extraer un SHA-256 válido del certificado"
fi

if [[ -z "$EXPECTED" ]]; then
  ok "APK firmado con un único certificado"
  echo "  SHA-256: $ACTUAL"
  exit 0
fi

EXPECTED_NORM="$(printf '%s' "$EXPECTED" | tr -d ':\r\n ' | tr '[:upper:]' '[:lower:]')"
if [[ "$EXPECTED_NORM" != "$ACTUAL" ]]; then
  fail "SHA-256 del certificado no coincide (esperado $EXPECTED_NORM, obtenido $ACTUAL)"
fi

ok "firma válida y SHA-256 del certificado coincide"
