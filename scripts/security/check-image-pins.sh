#!/usr/bin/env bash
# Verifica que las imágenes de Docker, Compose y CI estén fijadas por digest
# (@sha256:...) y no por un tag mutable como :latest.
#
# Uso:
#   scripts/security/check-image-pins.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fail=0

check_ref() {
  local ref="$1" where="$2"

  [[ -z "$ref" ]] && return 0
  # La imagen propia se despliega por tag inmutable sha-* y procedencia; su
  # referencia se parametriza en el .env de producción.
  [[ "$ref" == *'$'* ]] && return 0
  [[ "$ref" == "scratch" ]] && return 0
  [[ "$ref" == ghcr.io/gardic-coder/mednexo-api* ]] && return 0

  if [[ "$ref" =~ @sha256:[0-9a-f]{64}$ ]]; then
    if [[ "$ref" == *:latest@* ]]; then
      printf '✗ %s: usa :latest con digest; fija también un tag de versión: %s\n' "$where" "$ref" >&2
      fail=1
    fi
    return 0
  fi

  printf '✗ %s: imagen sin digest @sha256: %s\n' "$where" "$ref" >&2
  fail=1
}

# 1. Dockerfiles: directiva syntax y FROM.
while IFS= read -r hit; do
  file="${hit%%:*}"
  rest="${hit#*:}"
  line="${rest%%:*}"
  value="${rest#*:}"
  ref="$(sed -E 's/^# syntax=//; s/[[:space:]]+$//' <<<"$value")"
  check_ref "$ref" "$file:$line"
done < <(grep -RIn --include='*.Dockerfile' -E '^# syntax=' "$ROOT/infra/docker" 2>/dev/null || true)

while IFS= read -r hit; do
  file="${hit%%:*}"
  rest="${hit#*:}"
  line="${rest%%:*}"
  value="${rest#*:}"
  read -r -a parts <<<"$value"
  # FROM [--platform=...] imagen [AS alias]
  ref=""
  for part in "${parts[@]:1}"; do
    if [[ "$part" == --* ]]; then
      continue
    fi
    ref="$part"
    break
  done
  check_ref "$ref" "$file:$line"
done < <(grep -RIn --include='*.Dockerfile' -E '^[[:space:]]*FROM[[:space:]]' "$ROOT/infra/docker" 2>/dev/null || true)

# 2. Compose de desarrollo y producción.
while IFS= read -r hit; do
  file="${hit%%:*}"
  rest="${hit#*:}"
  line="${rest%%:*}"
  value="${rest#*:}"
  ref="$(sed -E 's/^[[:space:]]*image:[[:space:]]*//; s/[[:space:]]+#.*$//; s/[[:space:]]+$//' <<<"$value")"
  check_ref "$ref" "$file:$line"
done < <(grep -RInE --include='*.yaml' --include='*.yml' '^[[:space:]]*image:[[:space:]]*' \
  "$ROOT/infra/compose" "$ROOT/infra/deploy" 2>/dev/null || true)

# 3. Imágenes de servicios en workflows (p. ej. Postgres de CI).
while IFS= read -r hit; do
  file="${hit%%:*}"
  rest="${hit#*:}"
  line="${rest%%:*}"
  value="${rest#*:}"
  ref="$(sed -E 's/^[[:space:]]*image:[[:space:]]*//; s/[[:space:]]+#.*$//; s/[[:space:]]+$//' <<<"$value")"
  check_ref "$ref" "$file:$line"
done < <(grep -RInE --include='*.yml' --include='*.yaml' '^[[:space:]]*image:[[:space:]]*' \
  "$ROOT/.github/workflows" 2>/dev/null || true)

if (( fail )); then
  printf '\nFija cada imagen con tag de versión y digest, por ejemplo:\n' >&2
  printf '  image: python:3.13-slim@sha256:<64 hex>\n' >&2
  printf 'Puedes resolver el digest con:\n' >&2
  printf '  docker buildx imagetools inspect <imagen>:<tag> --format "{{json .Manifest.Digest}}"\n' >&2
  exit 1
fi

printf '✓ Todas las imágenes están fijadas por digest.\n'
