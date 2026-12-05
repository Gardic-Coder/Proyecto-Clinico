#!/usr/bin/env bash
# Verifica que un APK no permita tráfico HTTP en claro y declare
# networkSecurityConfig (#124, SEC-03).
#
# Uso:
#   scripts/check-apk-cleartext.sh ruta/al/app-release.apk
#
# Si no hay aapt/aapt2 disponible (máquina sin SDK de Android), se omite con
# aviso. En CI el SDK está instalado, así que la comprobación siempre corre.
set -euo pipefail

APK="${1:-}"
if [[ -z "$APK" || ! -f "$APK" ]]; then
  echo "uso: $0 <ruta-al-apk>" >&2
  exit 2
fi

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1" >&2; exit 1; }
skip() { printf '  \033[33m-\033[0m %s\n' "$1"; }

find_aapt() {
  if command -v aapt2 >/dev/null 2>&1; then
    command -v aapt2
    return 0
  fi
  if command -v aapt >/dev/null 2>&1; then
    command -v aapt
    return 0
  fi

  local sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
  [[ -n "$sdk" && -d "$sdk/build-tools" ]] || return 1

  local candidate
  candidate="$(find "$sdk/build-tools" -maxdepth 2 -type f \
    \( -name aapt2 -o -name aapt \) 2>/dev/null | sort -r | head -n 1 || true)"
  [[ -n "$candidate" ]] || return 1
  printf '%s\n' "$candidate"
}

AAPT="$(find_aapt || true)"
if [[ -z "$AAPT" ]]; then
  skip "aapt/aapt2 no encontrado; no se puede inspeccionar $APK"
  exit 0
fi

if [[ "$(basename "$AAPT")" == "aapt2" ]]; then
  TREE="$("$AAPT" dump xmltree --file AndroidManifest.xml "$APK")"
else
  TREE="$("$AAPT" dump xmltree "$APK" AndroidManifest.xml)"
fi

CLEARTEXT_LINE="$(grep -i 'usesCleartextTraffic' <<<"$TREE" || true)"
if [[ -n "$CLEARTEXT_LINE" ]]; then
  if grep -Eqi '(0xffffffff|\(type 0x12\)0x1|=\s*true)' <<<"$CLEARTEXT_LINE"; then
    fail "el APK permite tráfico claro: $CLEARTEXT_LINE"
  fi
  ok "usesCleartextTraffic desactivado en el manifest"
else
  skip "usesCleartextTraffic no está declarado (default seguro con targetSdk >= 28)"
fi

if grep -qi 'networkSecurityConfig' <<<"$TREE"; then
  ok "networkSecurityConfig declarado"
else
  fail "el APK no declara android:networkSecurityConfig"
fi
