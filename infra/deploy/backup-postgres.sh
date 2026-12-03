#!/usr/bin/env bash
# Genera un backup comprimido y verificado de Postgres con rotación automática.
#
# Uso:
#   ./backup-postgres.sh
# Cron diario sugerido (03:00 UTC):
#   0 3 * * * cd /opt/mednexo && ./backup-postgres.sh >> /opt/mednexo/backups/cron.log 2>&1
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$DIR/compose.prod.yaml"
ENV_FILE="$DIR/.env"
BACKUP_DIR="${BACKUP_DIR:-$DIR/backups}"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-14}"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_FILE="$BACKUP_DIR/mednexo-${TIMESTAMP}.dump"

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

echo "[$(date -u +%FT%TZ)] Iniciando backup de Postgres -> $OUT_FILE"

docker compose -f "$COMPOSE_FILE" exec -T postgres \
  pg_dump -U mednexo -d mednexo --format=custom --compress=9 --no-owner --no-privileges \
  > "$OUT_FILE"

[[ -s "$OUT_FILE" ]] || { rm -f "$OUT_FILE"; echo "ERROR: backup vacío" >&2; exit 1; }

# Verifica que pg_restore puede leer el catálogo del archivo dump.
docker compose -f "$COMPOSE_FILE" exec -T postgres pg_restore --list < "$OUT_FILE" >/dev/null

chmod 600 "$OUT_FILE"
sha256sum "$OUT_FILE" > "${OUT_FILE}.sha256"
chmod 600 "${OUT_FILE}.sha256"

# Rotación de backups antiguos.
find "$BACKUP_DIR" -maxdepth 1 -type f \( -name 'mednexo-*.dump' -o -name 'mednexo-*.dump.sha256' \) \
  -mtime +"$RETENTION_DAYS" -delete

SIZE="$(du -h "$OUT_FILE" | cut -f1)"
echo "[$(date -u +%FT%TZ)] Backup verificado OK ($SIZE): $OUT_FILE"
