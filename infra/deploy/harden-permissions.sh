#!/usr/bin/env bash
# SEC-23 / #144 — Reafirma propietario y permisos seguros del despliegue de MedNexo.
# Alcance estricto: MEDNEXO_DIR (por defecto /opt/mednexo). Nunca toca otros proyectos.
# Uso: sudo ./harden-permissions.sh [--verify]
set -euo pipefail
DIR="${MEDNEXO_DIR:-/opt/mednexo}"
VERIFY=0
[[ "${1:-}" == "--verify" ]] && VERIFY=1
[[ -d "$DIR" ]] || { echo "No existe $DIR" >&2; exit 1; }
if [[ "$VERIFY" -eq 1 ]]; then
  echo "== verificacion de $DIR (sin cambios) =="
  find "$DIR" -maxdepth 1 -printf '%M %u:%g %f\n' | sort
  exit 0
fi
[[ "$(id -u)" -eq 0 ]] || { echo "Requiere root: sudo ./harden-permissions.sh" >&2; exit 1; }
for f in .env .env.prod.example Caddyfile.example compose.prod.yaml \
         deploy.sh backup-postgres.sh restore-postgres.sh harden-permissions.sh; do
  [[ -e "$DIR/$f" ]] && chown root:root "$DIR/$f"
done
[[ -d "$DIR/backups" ]] && chown root:root "$DIR/backups"
chmod 600 "$DIR/.env"
chmod 644 "$DIR/.env.prod.example" "$DIR/Caddyfile.example" "$DIR/compose.prod.yaml"
chmod 755 "$DIR/deploy.sh" "$DIR/backup-postgres.sh" "$DIR/restore-postgres.sh" "$DIR/harden-permissions.sh"
chmod 700 "$DIR/backups"
echo "== permisos reafirmados en $DIR =="
find "$DIR" -maxdepth 1 -printf '%M %u:%g %f\n' | sort
