#!/usr/bin/env bash
# Verifica que todas las GitHub Actions usadas en los workflows estén fijadas
# por SHA de commit (40 hex) y no por tag o rama mutable.
#
# Uso:
#   scripts/security/check-action-pins.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fail=0

while IFS= read -r hit; do
  file="${hit%%:*}"
  rest="${hit#*:}"
  line="${rest%%:*}"
  value="${rest#*:}"

  # valor: "        uses: owner/repo@ref # comentario"
  ref="$(sed -E 's/^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*//; s/[[:space:]]+#.*$//; s/[[:space:]]+$//' <<<"$value")"

  # Acciones locales y referencias a imágenes no llevan SHA de commit.
  [[ -z "$ref" ]] && continue
  [[ "$ref" == ./* ]] && continue
  [[ "$ref" == docker://* ]] && continue

  if [[ ! "$ref" =~ @[0-9a-f]{40}$ ]]; then
    printf '✗ %s:%s: action sin SHA fijo: %s\n' "$file" "$line" "$ref" >&2
    fail=1
  fi
done < <(grep -RIn --include='*.yml' --include='*.yaml' -E '^[[:space:]]*(-[[:space:]]+)?uses:' "$ROOT/.github/workflows" 2>/dev/null || true)

if (( fail )); then
  printf '\nFija cada action con el SHA completo del commit, por ejemplo:\n' >&2
  printf '  uses: actions/checkout@<sha40> # vX.Y.Z\n' >&2
  exit 1
fi

printf '✓ Todas las actions de los workflows están fijadas por SHA.\n'
