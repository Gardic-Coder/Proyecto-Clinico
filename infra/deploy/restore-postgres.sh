#!/usr/bin/env bash
# Restaura o verifica un backup `.dump` de Postgres creado por backup-postgres.sh.
#
# Uso:
#   ./restore-postgres.sh --verify-only backups/mednexo-20261203T030000Z.dump
#   ./restore-postgres.sh --yes backups/mednexo-20261203T030000Z.dump
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$DIR/compose.prod.yaml"

VERIFY_ONLY=0
AUTO_YES=0
DUMP_FILE=""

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
      sed -n '2,6p' "$0"
      exit 0
      ;;
    *)
      DUMP_FILE="$1"
      shift
      ;;
  esac
done

[[ -n "$DUMP_FILE" && -f "$DUMP_FILE" ]] || {
  echo "Uso: $0 [--verify-only | --yes] <ruta/al/backup.dump>" >&2
  exit 1
}

# 1. Validar checksum si existe archivo .sha256 contiguo.
if [[ -f "${DUMP_FILE}.sha256" ]]; then
  echo "==> Verificando checksum SHA-256..."
  sha256sum -c "${DUMP_FILE}.sha256"
fi

# 2. Validar legibilidad del archivo dump.
echo "==> Verificando estructura interna del dump..."
docker compose -f "$COMPOSE_FILE" exec -T postgres pg_restore --list < "$DUMP_FILE" >/dev/null

# 3. Modo seguro no destructivo: restaura en BD temporal, verifica tablas y limpia.
if [[ "$VERIFY_ONLY" -eq 1 ]]; then
  TEMP_DB="mednexo_restore_verify_$(date -u +%s)"
  echo "==> Restaurando en base temporal aislada ($TEMP_DB)..."
  trap 'docker compose -f "$COMPOSE_FILE" exec -T postgres psql -U mednexo -d postgres -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS \"$TEMP_DB\";" >/dev/null 2>&1 || true' EXIT

  docker compose -f "$COMPOSE_FILE" exec -T postgres \
    psql -U mednexo -d postgres -v ON_ERROR_STOP=1 \
    -c "CREATE DATABASE \"$TEMP_DB\" OWNER mednexo;" >/dev/null

  docker compose -f "$COMPOSE_FILE" exec -T postgres \
    pg_restore -U mednexo -d "$TEMP_DB" --no-owner --no-privileges --exit-on-error \
    < "$DUMP_FILE"

  echo "==> Auditando tablas restauradas en $TEMP_DB:"
  docker compose -f "$COMPOSE_FILE" exec -T postgres \
    psql -U mednexo -d "$TEMP_DB" -v ON_ERROR_STOP=1 -c \
    "SELECT 'schema_migrations' AS tabla, count(*) AS filas FROM schema_migrations
     UNION ALL SELECT 'users', count(*) FROM users
     UNION ALL SELECT 'audit_log', count(*) FROM audit_log;"

  echo "✓ Verificación de restore completada con éxito (producción intacta)."
  exit 0
fi

# 4. Restore completo en producción (destructivo: exige --yes).
if [[ "$AUTO_YES" -ne 1 ]]; then
  echo "ATENCIÓN: esto sobrescribirá la base de datos 'mednexo' en producción." >&2
  echo "Vuelve a ejecutar con --yes para confirmar, o usa --verify-only para probar sin riesgo." >&2
  exit 1
fi

echo "==> Tomando backup preventivo antes de restaurar..."
"$DIR/backup-postgres.sh"

echo "==> Deteniendo contenedor api..."
docker compose -f "$COMPOSE_FILE" stop api

echo "==> Restaurando base 'mednexo' desde $DUMP_FILE..."
docker compose -f "$COMPOSE_FILE" exec -T postgres \
  psql -U mednexo -d postgres -v ON_ERROR_STOP=1 \
  -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = 'mednexo' AND pid <> pg_backend_pid();" >/dev/null

docker compose -f "$COMPOSE_FILE" exec -T postgres \
  pg_restore -U mednexo -d mednexo --clean --if-exists --no-owner --no-privileges --exit-on-error \
  < "$DUMP_FILE"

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
