#!/usr/bin/env bash
# Genera un backup cifrado y firmado de Postgres con rotación automática (SEC-14 / #135).
#
# - Carga `.env` mediante parser seguro sin ejecutar código (`lib-safe-env.sh`).
# - Cifra el dump antes de persistirlo en disco (con `age` si BACKUP_AGE_RECIPIENT
#   está definido, o AES-256-GCM + firma Ed25519 vía `backup_crypto.py`).
# - Nunca deja dumps en claro en disco tras finalizar ni almacena MK/KEK/frases ZK.
#
# Cron diario sugerido (03:00 UTC) + verificación semanal `--verify-only`:
#   0 3 * * * cd /opt/mednexo && ./backup-postgres.sh >> /opt/mednexo/backups/cron.log 2>&1
#   30 4 * * 0 cd /opt/mednexo && ./restore-postgres.sh --verify-only "$(ls -t backups/mednexo-*.dump.enc | head -n1)" >> /opt/mednexo/backups/verify.log 2>&1
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$DIR/compose.prod.yaml"
ENV_FILE="$DIR/.env"
BACKUP_DIR="${BACKUP_DIR:-$DIR/backups}"

# shellcheck source=infra/deploy/lib-safe-env.sh disable=SC1091
. "$DIR/lib-safe-env.sh"

if [[ -f "$ENV_FILE" ]]; then
  load_safe_env "$ENV_FILE"
fi

RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-14}"
BACKUP_KEY_VERSION="${BACKUP_KEY_VERSION:-1}"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
PLAIN_TMP="$(mktemp "${TMPDIR:-/tmp}/mednexo-pg-${TIMESTAMP}.XXXXXX.dump")"
trap 'rm -f "$PLAIN_TMP"' EXIT
chmod 600 "$PLAIN_TMP"

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

echo "[$(date -u +%FT%TZ)] Generando dump temporal verificado de Postgres..."
docker compose -f "$COMPOSE_FILE" exec -T postgres \
  pg_dump -U mednexo -d mednexo --format=custom --compress=9 --no-owner --no-privileges \
  > "$PLAIN_TMP"

[[ -s "$PLAIN_TMP" ]] || { echo "ERROR: backup vacío" >&2; exit 1; }
docker compose -f "$COMPOSE_FILE" exec -T postgres pg_restore --list < "$PLAIN_TMP" >/dev/null

if [[ -n "${BACKUP_AGE_RECIPIENT:-}" ]] && command -v age >/dev/null 2>&1; then
  OUT_FILE="$BACKUP_DIR/mednexo-${TIMESTAMP}.dump.age"
  age -r "$BACKUP_AGE_RECIPIENT" -o "$OUT_FILE" "$PLAIN_TMP"
  chmod 600 "$OUT_FILE"
  if [[ -n "${BACKUP_SIGN_PRIV_KEY:-}" && -f "${BACKUP_SIGN_PRIV_KEY}" ]]; then
    openssl dgst -sha256 -sign "$BACKUP_SIGN_PRIV_KEY" -out "${OUT_FILE}.sig" "$OUT_FILE"
    chmod 600 "${OUT_FILE}.sig"
  fi
else
  [[ -n "${BACKUP_ENC_KEY_FILE:-}" && -f "${BACKUP_ENC_KEY_FILE}" ]] || {
    echo "ERROR SEC-14: define BACKUP_AGE_RECIPIENT o BACKUP_ENC_KEY_FILE + BACKUP_SIGN_PRIV_KEY." >&2
    exit 1
  }
  [[ -n "${BACKUP_SIGN_PRIV_KEY:-}" && -f "${BACKUP_SIGN_PRIV_KEY}" ]] || {
    echo "ERROR SEC-14: falta BACKUP_SIGN_PRIV_KEY para firmar el backup." >&2
    exit 1
  }
  OUT_FILE="$BACKUP_DIR/mednexo-${TIMESTAMP}.dump.enc"
  python3 "$DIR/backup_crypto.py" seal \
    --in "$PLAIN_TMP" \
    --out "$OUT_FILE" \
    --sig "${OUT_FILE}.sig" \
    --enc-key "$BACKUP_ENC_KEY_FILE" \
    --sign-priv "$BACKUP_SIGN_PRIV_KEY" \
    --key-version "$BACKUP_KEY_VERSION"
  chmod 600 "$OUT_FILE" "${OUT_FILE}.sig"
fi

# Rotación de backups cifrados antiguos.
find "$BACKUP_DIR" -maxdepth 1 -type f \( -name 'mednexo-*.dump.enc' -o -name 'mednexo-*.dump.enc.sig' -o -name 'mednexo-*.dump.age' -o -name 'mednexo-*.dump.age.sig' \) \
  -mtime +"$RETENTION_DAYS" -delete

SIZE="$(du -h "$OUT_FILE" | cut -f1)"
echo "[$(date -u +%FT%TZ)] Backup cifrado y firmado OK ($SIZE): $OUT_FILE"
