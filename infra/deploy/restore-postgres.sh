#!/usr/bin/env bash
# Restaura o verifica un backup cifrado y firmado de Postgres (SEC-14 / #135).
#
# - Verifica obligatoriamente la firma criptográfica ANTES de descifrar.
# - Soporta `--verify-only` para auditoría periódica no destructiva en BD temporal.
#
# Uso:
#   ./restore-postgres.sh --verify-only backups/mednexo-20261223T030000Z.dump.enc
#   ./restore-postgres.sh --yes backups/mednexo-20261223T030000Z.dump.enc
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$DIR/compose.prod.yaml"
ENV_FILE="$DIR/.env"

# shellcheck source=infra/deploy/lib-safe-env.sh disable=SC1091
. "$DIR/lib-safe-env.sh"

if [[ -f "$ENV_FILE" ]]; then
  load_safe_env "$ENV_FILE"
fi

VERIFY_ONLY=0
AUTO_YES=0
BACKUP_FILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --verify-only)
      VERIFY_ONLY=1
      shift
      ;;
    --yes)
      AUTO_YES=1
      shift
      ;;
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *)
      BACKUP_FILE="$1"
      shift
      ;;
  esac
done

[[ -n "$BACKUP_FILE" && -f "$BACKUP_FILE" ]] || {
  echo "Uso: $0 [--verify-only | --yes] <ruta/al/backup.dump.enc|.dump.age>" >&2
  exit 1
}

SIG_FILE="${BACKUP_FILE}.sig"
[[ -f "$SIG_FILE" ]] || {
  echo "ERROR SEC-14: falta firma criptográfica obligatoria ($SIG_FILE)." >&2
  exit 1
}

PLAIN_TMP="$(mktemp "${TMPDIR:-/tmp}/mednexo-restore.XXXXXX.dump")"
TEMP_DB=""
# shellcheck disable=SC2329
cleanup() {
  rm -f "$PLAIN_TMP"
  if [[ -n "$TEMP_DB" ]]; then
    docker compose -f "$COMPOSE_FILE" exec -T postgres \
      psql -U mednexo -d postgres -v ON_ERROR_STOP=1 \
      -c "DROP DATABASE IF EXISTS \"$TEMP_DB\";" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT
chmod 600 "$PLAIN_TMP"

# 1. Verificar firma y descifrar de forma autenticada.
if [[ "$BACKUP_FILE" == *.dump.age ]]; then
  [[ -n "${BACKUP_SIGN_PUB_KEY:-}" && -f "${BACKUP_SIGN_PUB_KEY}" ]] || {
    echo "ERROR SEC-14: falta BACKUP_SIGN_PUB_KEY." >&2
    exit 1
  }
  openssl dgst -sha256 -verify "$BACKUP_SIGN_PUB_KEY" -signature "$SIG_FILE" "$BACKUP_FILE"
  [[ -n "${BACKUP_AGE_IDENTITY:-}" && -f "${BACKUP_AGE_IDENTITY}" ]] || {
    echo "ERROR SEC-14: falta BACKUP_AGE_IDENTITY (custodiada fuera de la VPS)." >&2
    exit 1
  }
  age -d -i "$BACKUP_AGE_IDENTITY" -o "$PLAIN_TMP" "$BACKUP_FILE"
else
  [[ -n "${BACKUP_ENC_KEY_FILE:-}" && -f "${BACKUP_ENC_KEY_FILE}" ]] || {
    echo "ERROR SEC-14: falta BACKUP_ENC_KEY_FILE." >&2
    exit 1
  }
  [[ -n "${BACKUP_SIGN_PUB_KEY:-}" && -f "${BACKUP_SIGN_PUB_KEY}" ]] || {
    echo "ERROR SEC-14: falta BACKUP_SIGN_PUB_KEY." >&2
    exit 1
  }
  echo "==> Verificando firma Ed25519, key_version y descifrando backup..."
  python3 "$DIR/backup_crypto.py" open \
    --in "$BACKUP_FILE" \
    --sig "$SIG_FILE" \
    --out "$PLAIN_TMP" \
    --enc-key "$BACKUP_ENC_KEY_FILE" \
    --sign-pub "$BACKUP_SIGN_PUB_KEY" \
    --expected-min-key-version "${BACKUP_MIN_KEY_VERSION:-1}"
fi

# 2. Validar estructura interna del dump descifrado.
echo "==> Verificando catálogo pg_restore..."
docker compose -f "$COMPOSE_FILE" exec -T postgres pg_restore --list < "$PLAIN_TMP" >/dev/null

# 3. Modo seguro no destructivo: restaura en BD temporal y audita tablas.
if [[ "$VERIFY_ONLY" -eq 1 ]]; then
  TEMP_DB="mednexo_restore_verify_$(date -u +%s)"
  echo "==> Restaurando en base temporal aislada ($TEMP_DB)..."
  docker compose -f "$COMPOSE_FILE" exec -T postgres \
    psql -U mednexo -d postgres -v ON_ERROR_STOP=1 \
    -c "CREATE DATABASE \"$TEMP_DB\" OWNER mednexo;" >/dev/null

  docker compose -f "$COMPOSE_FILE" exec -T postgres \
    pg_restore -U mednexo -d "$TEMP_DB" --no-owner --no-privileges --exit-on-error \
    < "$PLAIN_TMP"

  docker compose -f "$COMPOSE_FILE" exec -T postgres \
    psql -U mednexo -d "$TEMP_DB" -v ON_ERROR_STOP=1 -c \
    "SELECT 'schema_migrations' AS tabla, count(*) AS filas FROM schema_migrations
     UNION ALL SELECT 'users', count(*) FROM users
     UNION ALL SELECT 'audit_log', count(*) FROM audit_log;"

  echo "✓ Verificación de restore cifrado/firmado completada (producción intacta)."
  exit 0
fi

# 4. Restore completo en producción (destructivo: exige --yes).
if [[ "$AUTO_YES" -ne 1 ]]; then
  echo "ATENCIÓN: sobrescribirá la base 'mednexo' en producción. Usa --yes o --verify-only." >&2
  exit 1
fi

echo "==> Tomando backup preventivo cifrado antes de restaurar..."
"$DIR/backup-postgres.sh"

echo "==> Deteniendo contenedor api..."
docker compose -f "$COMPOSE_FILE" stop api

echo "==> Restaurando base 'mednexo' desde backup verificado..."
docker compose -f "$COMPOSE_FILE" exec -T postgres \
  psql -U mednexo -d postgres -v ON_ERROR_STOP=1 \
  -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = 'mednexo' AND pid <> pg_backend_pid();" >/dev/null

docker compose -f "$COMPOSE_FILE" exec -T postgres \
  pg_restore -U mednexo -d mednexo --clean --if-exists --no-owner --no-privileges --exit-on-error \
  < "$PLAIN_TMP"

echo "==> Reiniciando contenedor api..."
docker compose -f "$COMPOSE_FILE" start api

for _ in $(seq 1 20); do
  if curl -fsS http://127.0.0.1:8080/readyz >/dev/null 2>&1; then
    echo "✓ Restore completo aplicado y /readyz OK."
    exit 0
  fi
  sleep 2
done

echo "ERROR: api no respondió /readyz tras restaurar." >&2
exit 1
