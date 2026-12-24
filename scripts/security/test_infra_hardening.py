#!/usr/bin/env python3
"""Tests automatizados para hardening de infra, retención y alertas (#34)."""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    secrets_override = (ROOT / "infra" / "deploy" / "compose.secrets.override.yaml").read_text(encoding="utf-8")
    for required in [
        "secrets:",
        "POSTGRES_PASSWORD_FILE:",
        "JWT_SECRET_FILE:",
        "MAPPING_KEY_FILE:",
        "AI_TOKEN_FILE:",
        "OPENROUTER_API_KEY_FILE:",
        "S3_SECRET_KEY_FILE:",
    ]:
        assert required in secrets_override, f"Falta '{required}' en compose.secrets.override.yaml"

    prune_sql = (ROOT / "infra" / "deploy" / "prune-metrics.sql").read_text(encoding="utf-8")
    for required in ["INTERVAL '90 days'", "INTERVAL '60 days'", "INTERVAL '180 days'", "telemetry_events", "telemetry_errors", "audit_log"]:
        assert required in prune_sql, f"Falta '{required}' en prune-metrics.sql"
    assert "DROP TABLE" not in prune_sql.upper()
    assert "TRUNCATE" not in prune_sql.upper()

    alerts_sh = (ROOT / "infra" / "deploy" / "health-and-alerts.sh").read_text(encoding="utf-8")
    assert 'source "$ENV_FILE"' not in alerts_sh
    for required in ["load_safe_env", "/healthz", "/readyz", "DISK_WARN_PCT", "MAX_BACKUP_AGE_HOURS", "ALERT_WEBHOOK_URL"]:
        assert required in alerts_sh, f"Falta '{required}' en health-and-alerts.sh"

    runbook = (ROOT / "docs" / "deploy" / "infra-hardening-and-alerts.md").read_text(encoding="utf-8")
    for required in ["Docker secrets", "pgvector", "PWA", "S3", "TEE", "Rollback", "SERVER_AI_ENABLED=false", "90 días", "60 días"]:
        assert required in runbook, f"Falta '{required}' en infra-hardening-and-alerts.md"

    print("✓ Tests de hardening infra, retención y alertas (#34) OK.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
