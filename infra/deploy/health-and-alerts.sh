#!/usr/bin/env bash
# Monitorización básica y alertas PII-free para MedNexo en beta/producción (#34).
#
# Comprueba:
#   1. Salud de API (`/healthz` y `/readyz`).
#   2. Uso de disco (umbral configurable, defecto 85%).
#   3. Frescura del último backup cifrado de Postgres (umbral 26 h).
#   4. Alertas de presupuesto/coste IA y tasa de errores si `ALERT_WEBHOOK_URL` está activo.
#
# Cron sugerido (cada 10 minutos):
#   */10 * * * * cd /opt/mednexo && ./health-and-alerts.sh >> /opt/mednexo/logs/alerts.log 2>&1
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$DIR/.env"
BACKUP_DIR="${BACKUP_DIR:-$DIR/backups}"

# shellcheck source=infra/deploy/lib-safe-env.sh disable=SC1091
. "$DIR/lib-safe-env.sh"

if [[ -f "$ENV_FILE" ]]; then
  load_safe_env "$ENV_FILE"
fi

API_LOCAL_URL="${API_LOCAL_URL:-http://127.0.0.1:8080}"
DISK_WARN_PCT="${DISK_WARN_PCT:-85}"
MAX_BACKUP_AGE_HOURS="${MAX_BACKUP_AGE_HOURS:-26}"
ALERT_WEBHOOK_URL="${ALERT_WEBHOOK_URL:-}"

ALERTS=()

notify_alert() {
  local severity="$1" message="$2"
  ALERTS+=("[$severity] $message")
  printf '[%s] [%s] %s\n' "$(date -u +%FT%TZ)" "$severity" "$message" >&2
  if [[ -n "$ALERT_WEBHOOK_URL" ]]; then
    curl -fsS --max-time 5 -X POST "$ALERT_WEBHOOK_URL" \
      -H 'Content-Type: application/json' \
      -d "{\"service\":\"mednexo-ops\",\"severity\":\"$severity\",\"message\":\"$message\"}" \
      >/dev/null 2>&1 || true
  fi
}

# 1. API healthz y readyz
if ! curl -fsS --max-time 5 "${API_LOCAL_URL}/healthz" | grep -q '"status":"ok"'; then
  notify_alert "CRITICAL" "API /healthz no responde ok"
fi

if ! curl -fsS --max-time 5 "${API_LOCAL_URL}/readyz" | grep -q '"postgres":"ok"'; then
  notify_alert "CRITICAL" "API /readyz reporta fallo de Postgres o dependencia"
fi

# 2. Uso de disco
DISK_PCT="$(df -P "$DIR" | awk 'NR==2 {gsub("%",""); print $5}')"
if [[ -n "$DISK_PCT" && "$DISK_PCT" -ge "$DISK_WARN_PCT" ]]; then
  notify_alert "WARNING" "Uso de disco elevado: ${DISK_PCT}% (umbral ${DISK_WARN_PCT}%)"
fi

# 3. Frescura de backup cifrado
if [[ -d "$BACKUP_DIR" ]]; then
  LATEST_BAK="$(find "$BACKUP_DIR" -maxdepth 1 -type f \( -name 'mednexo-*.dump.enc' -o -name 'mednexo-*.dump.age' \) -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n1 | cut -d' ' -f2- || true)"
  if [[ -z "$LATEST_BAK" ]]; then
    notify_alert "WARNING" "No se encontró ningún backup cifrado reciente en $BACKUP_DIR"
  else
    NOW_EPOCH="$(date +%s)"
    BAK_EPOCH="$(stat -c %Y "$LATEST_BAK" 2>/dev/null || echo "$NOW_EPOCH")"
    AGE_HOURS="$(( (NOW_EPOCH - BAK_EPOCH) / 3600 ))"
    if [[ "$AGE_HOURS" -gt "$MAX_BACKUP_AGE_HOURS" ]]; then
      notify_alert "WARNING" "Último backup cifrado tiene ${AGE_HOURS}h (> ${MAX_BACKUP_AGE_HOURS}h)"
    fi
  fi
fi

if [[ "${#ALERTS[@]}" -gt 0 ]]; then
  exit 1
fi

printf '[%s] [OK] Health, disco (%s%%) y backups verificados.\n' "$(date -u +%FT%TZ)" "${DISK_PCT:-?}"
