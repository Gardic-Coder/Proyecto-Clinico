#!/usr/bin/env python3
"""Tests automatizados de SEC-14 (#135): backups cifrados/firmados y .env seguro."""

from __future__ import annotations

import json
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "infra" / "deploy"))

import backup_crypto  # noqa: E402


def test_safe_env_blocks_command_injection() -> None:
    pwn_marker = Path(tempfile.gettempdir()) / "mednexo_sec14_should_not_exist"
    if pwn_marker.exists():
        pwn_marker.unlink()

    malicious_env = f"""
# Comentario
POSTGRES_PASSWORD="secret_$(touch {pwn_marker})"
JWT_SECRET=`touch {pwn_marker}`
export SAFE_KEY=valor_literal
"""
    parsed = backup_crypto.parse_safe_env(malicious_env)
    assert not pwn_marker.exists(), "ERROR: el parser .env ejecutó código!"
    assert parsed["POSTGRES_PASSWORD"] == f"secret_$(touch {pwn_marker})"
    assert parsed["SAFE_KEY"] == "valor_literal"

    # Clave con inyección debe ser rechazada
    try:
        backup_crypto.parse_safe_env("BAD;KEY=123\n")
        raise AssertionError("Debió rechazar clave con ';'")
    except ValueError:
        pass


def test_encrypted_signed_backup_roundtrip_and_tamper_rejection() -> None:
    with tempfile.TemporaryDirectory() as td:
        d = Path(td)
        enc_key = d / "backup.key"
        sign_priv = d / "sign.priv.pem"
        sign_pub = d / "sign.pub.pem"
        backup_crypto.generate_keys(enc_key, sign_priv, sign_pub)

        plain_dump = d / "synthetic.dump"
        secret_blob_marker = "SYNTHETIC_ZK_BLOB_ROW_01950f3a_KEY_VERSION_2"
        plain_dump.write_bytes(secret_blob_marker.encode("utf-8"))

        enc_file = d / "mednexo.dump.enc"
        sig_file = d / "mednexo.dump.enc.sig"
        backup_crypto.seal_backup(
            plain_dump, enc_file, sig_file, enc_key, sign_priv, key_version=2
        )

        # Cero texto plano en el artefacto cifrado
        raw_enc = enc_file.read_bytes()
        assert secret_blob_marker.encode("utf-8") not in raw_enc

        # Restore válido
        restored = d / "restored.dump"
        manifest = backup_crypto.open_backup(
            enc_file, sig_file, restored, enc_key, sign_pub, expected_min_key_version=2
        )
        assert manifest["key_version"] == 2
        assert restored.read_bytes() == plain_dump.read_bytes()

        # Rechazo de key_version incompatible
        try:
            backup_crypto.verify_backup(enc_file, sig_file, sign_pub, expected_min_key_version=3)
            raise AssertionError("Debió rechazar key_version < 3")
        except ValueError:
            pass

        # Rechazo de firma manipulada
        sig_data = json.loads(sig_file.read_text(encoding="utf-8"))
        sig_data["signature_b64"] = "AAAA" + sig_data["signature_b64"][4:]
        tampered_sig = d / "tampered.sig"
        tampered_sig.write_text(json.dumps(sig_data), encoding="utf-8")
        try:
            backup_crypto.verify_backup(enc_file, tampered_sig, sign_pub)
            raise AssertionError("Debió rechazar firma Ed25519 inválida")
        except ValueError:
            pass

        # Rechazo de ciphertext alterado
        tampered_enc = d / "tampered.dump.enc"
        bad_bytes = bytearray(raw_enc)
        bad_bytes[-1] ^= 0xFF
        tampered_enc.write_bytes(bytes(bad_bytes))
        try:
            backup_crypto.verify_backup(tampered_enc, sig_file, sign_pub)
            raise AssertionError("Debió rechazar ciphertext alterado")
        except ValueError:
            pass


def test_deploy_scripts_do_not_source_env() -> None:
    for name in ("backup-postgres.sh", "restore-postgres.sh", "deploy.sh"):
        text = (ROOT / "infra" / "deploy" / name).read_text(encoding="utf-8")
        assert 'source "$ENV_FILE"' not in text, f"{name} todavía hace source .env"
        assert "load_safe_env" in text, f"{name} debe usar load_safe_env"


def main() -> int:
    test_safe_env_blocks_command_injection()
    test_encrypted_signed_backup_roundtrip_and_tamper_rejection()
    test_deploy_scripts_do_not_source_env()
    print("✓ Tests SEC-14 (#135) OK: parser .env seguro, backup cifrado/firmado y rechazo de manipulación.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
