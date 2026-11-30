#!/usr/bin/env bash
# Prueba de extremo a extremo del MVP: auth -> subida -> OCR/ASR -> anonimización.
#
# Uso:
#   scripts/e2e.sh [URL]
#
# Requiere: curl, jq y el stack levantado (make up).
set -euo pipefail

API="${1:-http://127.0.0.1:8080}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="$ROOT/bench/fixtures/ocr/lab-000.png"
AUDIO="$ROOT/bench/fixtures/asr/asr-000.wav"
EMAIL="e2e-$(date +%s)-$RANDOM@example.com"
PASSWORD="mednexo-e2e-password"

pass() { printf '  \033[32m✓\033[0m %s\n' "$1"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1"; exit 1; }

wait_job() {
  local id="$1" deadline=$((SECONDS + 900)) body status
  while (( SECONDS < deadline )); do
    body="$(curl -sf -H "Authorization: Bearer $ACCESS" "$API/v1/jobs/$id")" || fail "no se pudo consultar el job"
    status="$(jq -r '.status' <<<"$body")"
    case "$status" in
      done) printf '%s' "$body"; return 0 ;;
      failed) jq -r '.error // "sin detalle"' <<<"$body" >&2; return 1 ;;
    esac
    sleep 1
  done
  return 1
}

# Comprueba que ningún valor sensible del ground truth quedó en el texto.
assert_redacted() {
  local body="$1" gt_file="$2" tmp
  tmp="$(mktemp)"
  printf '%s' "$body" >"$tmp"
  python3 - "$gt_file" "$tmp" <<'PY'
import json, sys
case = json.load(open(sys.argv[1]))
body = json.load(open(sys.argv[2]))
text = (body.get("result") or {}).get("text", "")
leaks = [
    s["value"]
    for s in case["spans"]
    if s["type"] != "FECHA" and s["value"] and s["value"] in text
]
print(json.dumps({"leaks": leaks, "chars": len(text)}))
PY
  rm -f "$tmp"
}

echo "== MedNexo e2e =="
echo "API: $API"

echo "[1/6] registro"
REG="$(curl -sf -X POST "$API/v1/auth/register" \
  -H 'Content-Type: application/json' \
  -d "{\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\"}")" || fail "registro falló"
ACCESS="$(jq -r '.tokens.access_token' <<<"$REG")"
REFRESH="$(jq -r '.tokens.refresh_token' <<<"$REG")"
[[ -n "$ACCESS" && "$ACCESS" != "null" ]] || fail "sin access_token"
pass "usuario $EMAIL"

echo "[2/6] login y refresco"
LOGIN="$(curl -sf -X POST "$API/v1/auth/login" \
  -H 'Content-Type: application/json' \
  -d "{\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\"}")" || fail "login falló"
ACCESS="$(jq -r '.tokens.access_token' <<<"$LOGIN")"
REFRESH="$(jq -r '.tokens.refresh_token' <<<"$LOGIN")"
ROT="$(curl -sf -X POST "$API/v1/auth/refresh" \
  -H 'Content-Type: application/json' \
  -d "{\"refresh_token\":\"$REFRESH\"}")" || fail "refresh falló"
ACCESS="$(jq -r '.access_token' <<<"$ROT")"
pass "token rotado"

echo "[3/6] /v1/me"
ME="$(curl -sf -H "Authorization: Bearer $ACCESS" "$API/v1/me")" || fail "/me falló"
[[ "$(jq -r '.email' <<<"$ME")" == "$EMAIL" ]] || fail "email distinto"
pass "sesión válida"

echo "[4/6] OCR + anonimización"
JOB="$(curl -sf -X POST "$API/v1/jobs" \
  -H "Authorization: Bearer $ACCESS" \
  -F "kind=ocr" -F "file=@$IMAGE;type=image/png")" || fail "subida OCR falló"
JOB_ID="$(jq -r '.id' <<<"$JOB")"
BODY="$(wait_job "$JOB_ID")" || fail "job OCR falló"
RESULT="$(assert_redacted "$BODY" "$ROOT/bench/fixtures/ocr/lab-000.json")"
LEAKS="$(jq -r '.leaks | length' <<<"$RESULT")"
CHARS="$(jq -r '.chars' <<<"$RESULT")"
[[ "$LEAKS" == "0" ]] || fail "OCR dejó $LEAKS identificadores: $(jq -c '.leaks' <<<"$RESULT")"
(( CHARS > 100 )) || fail "texto OCR sospechosamente corto ($CHARS caracteres)"
pass "texto de $CHARS caracteres, 0 fugas"
MAP_COUNT="$(jq -r '.mapping | length' <<<"$BODY")"
pass "mapeo reversible con $MAP_COUNT tokens"

echo "[5/6] ASR + anonimización"
JOB="$(curl -sf -X POST "$API/v1/jobs" \
  -H "Authorization: Bearer $ACCESS" \
  -F "kind=asr" -F "file=@$AUDIO;type=audio/wav")" || fail "subida ASR falló"
JOB_ID="$(jq -r '.id' <<<"$JOB")"
BODY="$(wait_job "$JOB_ID")" || fail "job ASR falló"
RESULT="$(assert_redacted "$BODY" "$ROOT/bench/fixtures/asr/asr-000.json")"
LEAKS="$(jq -r '.leaks | length' <<<"$RESULT")"
CHARS="$(jq -r '.chars' <<<"$RESULT")"
[[ "$LEAKS" == "0" ]] || fail "ASR dejó $LEAKS identificadores: $(jq -c '.leaks' <<<"$RESULT")"
(( CHARS > 40 )) || fail "texto ASR sospechosamente corto ($CHARS caracteres)"
pass "texto de $CHARS caracteres, 0 fugas"

echo "[6/6] borrado del trabajo"
curl -sf -X DELETE -H "Authorization: Bearer $ACCESS" "$API/v1/jobs/$JOB_ID" || fail "delete falló"
CODE="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $ACCESS" "$API/v1/jobs/$JOB_ID")"
[[ "$CODE" == "404" ]] || fail "el job borrado sigue accesible ($CODE)"
pass "job eliminado"

echo
echo "E2E OK"
