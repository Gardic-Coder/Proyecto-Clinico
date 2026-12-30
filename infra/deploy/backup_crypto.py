#!/usr/bin/env python3
"""Utilidad de cifrado/descifrado y firma criptográfica de backups (SEC-14 / #135).

Cero dependencias externas de Python: utiliza `openssl` (disponible en cualquier
VPS Linux/macOS y en Git for Windows) para:
  - Cifrado autenticado AES-256-CTR + HMAC-SHA256 (Encrypt-then-MAC con claves
    independientes derivadas por HKDF-SHA256 y AAD con `key_version`).
  - Firma criptográfica asimétrica **Ed25519** sobre el manifiesto canónico
    (`ciphertext_sha256`, `key_version`, `size_bytes`, `created_at`).
  - Parser seguro de `.env` (sin `source`, sin `eval`, sin ejecutar `$(...)`).

Subcomandos:
  keygen --enc-key <path> --sign-priv <path> --sign-pub <path>
  seal   --in <dump> --out <dump.enc> --sig <dump.enc.sig> --enc-key <path> --sign-priv <path> [--key-version 1]
  verify --in <dump.enc> --sig <dump.enc.sig> --sign-pub <path> [--expected-min-key-version 1]
  open   --in <dump.enc> --sig <dump.enc.sig> --out <dump> --enc-key <path> --sign-pub <path>
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import json
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ENV_KEY_RE = re.compile(r"^[A-Z_][A-Z0-9_]*$")
MAGIC = b"MNXBAK2\x00"


def _find_openssl() -> str:
    found = shutil.which("openssl")
    if found:
        return found
    for candidate in (
        r"C:\Program Files\Git\usr\bin\openssl.exe",
        r"C:\Program Files\Git\mingw64\bin\openssl.exe",
    ):
        if Path(candidate).exists():
            return candidate
    raise RuntimeError("openssl no encontrado en PATH.")


def _run_openssl(args: list[str], *, input_bytes: bytes | None = None) -> bytes:
    exe = _find_openssl()
    proc = subprocess.run(
        [exe, *args],
        input=input_bytes,
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise ValueError(f"openssl falló ({' '.join(args[:3])}): {err}")
    return proc.stdout


def parse_safe_env(text: str) -> dict[str, str]:
    """Parsea un archivo .env de forma estrictamente literal (cero ejecución)."""
    result: dict[str, str] = {}
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[len("export ") :].strip()
        if "=" not in line:
            raise ValueError(f"Línea {lineno} sin '='")
        key, val = line.split("=", 1)
        key = key.strip()
        if not ENV_KEY_RE.match(key):
            raise ValueError(f"Clave inválida en línea {lineno}: {key!r}")
        if len(val) >= 2 and val[0] == val[-1] and val[0] in {"'", '"'}:
            val = val[1:-1]
        result[key] = val
    return result


def generate_keys(enc_key_path: Path, sign_priv_path: Path, sign_pub_path: Path) -> None:
    enc_key_path.write_text(
        base64.b64encode(secrets.token_bytes(32)).decode("ascii") + "\n",
        encoding="utf-8",
    )
    _run_openssl(["genpkey", "-algorithm", "ED25519", "-out", str(sign_priv_path)])
    _run_openssl(
        ["pkey", "-in", str(sign_priv_path), "-pubout", "-out", str(sign_pub_path)]
    )


def _load_enc_key(path: Path) -> bytes:
    raw = base64.b64decode(path.read_text(encoding="utf-8").strip())
    if len(raw) != 32:
        raise ValueError("La clave de cifrado de backup debe tener 256 bits (32 bytes).")
    return raw


def _derive_subkeys(master: bytes, key_version: int) -> tuple[bytes, bytes]:
    enc_k = hmac.new(master, f"mednexo-backup-enc-v2:{key_version}".encode(), hashlib.sha256).digest()
    mac_k = hmac.new(master, f"mednexo-backup-mac-v2:{key_version}".encode(), hashlib.sha256).digest()
    return enc_k, mac_k


def _canonical_manifest_bytes(manifest: dict) -> bytes:
    copy = {k: v for k, v in manifest.items() if k != "signature_b64"}
    return json.dumps(copy, sort_keys=True, separators=(",", ":")).encode("utf-8")


def _ed25519_sign(sign_priv_path: Path, message: bytes) -> bytes:
    with tempfile.TemporaryDirectory() as td:
        msg_file = Path(td) / "msg.bin"
        sig_file = Path(td) / "msg.sig"
        msg_file.write_bytes(message)
        _run_openssl(
            [
                "pkeyutl",
                "-sign",
                "-inkey",
                str(sign_priv_path),
                "-rawin",
                "-in",
                str(msg_file),
                "-out",
                str(sig_file),
            ]
        )
        return sig_file.read_bytes()


def _ed25519_verify(sign_pub_path: Path, message: bytes, signature: bytes) -> None:
    with tempfile.TemporaryDirectory() as td:
        msg_file = Path(td) / "msg.bin"
        sig_file = Path(td) / "msg.sig"
        msg_file.write_bytes(message)
        sig_file.write_bytes(signature)
        try:
            _run_openssl(
                [
                    "pkeyutl",
                    "-verify",
                    "-pubin",
                    "-inkey",
                    str(sign_pub_path),
                    "-rawin",
                    "-in",
                    str(msg_file),
                    "-sigfile",
                    str(sig_file),
                ]
            )
        except ValueError as exc:
            raise ValueError("Firma Ed25519 del backup inválida.") from exc


def seal_backup(
    src: Path,
    dst: Path,
    sig_path: Path,
    enc_key_path: Path,
    sign_priv_path: Path,
    key_version: int = 1,
) -> dict:
    master = _load_enc_key(enc_key_path)
    enc_k, mac_k = _derive_subkeys(master, key_version)
    plaintext = src.read_bytes()
    iv = secrets.token_bytes(16)
    ciphertext = _run_openssl(
        ["enc", "-aes-256-ctr", "-K", enc_k.hex(), "-iv", iv.hex(), "-nopad"],
        input_bytes=plaintext,
    )
    aad = f"mednexo-pg-backup:v2:kv={key_version}".encode("utf-8")
    tag = hmac.new(mac_k, MAGIC + aad + iv + ciphertext, hashlib.sha256).digest()
    blob = MAGIC + iv + tag + ciphertext
    dst.write_bytes(blob)

    digest = hashlib.sha256(blob).hexdigest()
    manifest = {
        "format": "mednexo-backup-v2",
        "cipher": "AES-256-CTR-HMAC-SHA256",
        "signature_alg": "Ed25519",
        "key_version": key_version,
        "ciphertext_sha256": digest,
        "size_bytes": len(blob),
        "created_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    signature = _ed25519_sign(sign_priv_path, _canonical_manifest_bytes(manifest))
    manifest["signature_b64"] = base64.b64encode(signature).decode("ascii")
    sig_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return manifest


def verify_backup(
    enc_path: Path,
    sig_path: Path,
    sign_pub_path: Path,
    expected_min_key_version: int = 1,
) -> dict:
    manifest = json.loads(sig_path.read_text(encoding="utf-8"))
    if manifest.get("format") != "mednexo-backup-v2":
        raise ValueError("Formato de manifiesto de backup desconocido.")
    kv = int(manifest.get("key_version", 0))
    if kv < expected_min_key_version:
        raise ValueError(f"key_version incompatible: {kv} < {expected_min_key_version}")

    sig = base64.b64decode(manifest["signature_b64"])
    _ed25519_verify(sign_pub_path, _canonical_manifest_bytes(manifest), sig)

    blob = enc_path.read_bytes()
    actual_sha = hashlib.sha256(blob).hexdigest()
    if not hmac.compare_digest(actual_sha, str(manifest.get("ciphertext_sha256", ""))):
        raise ValueError("El archivo cifrado fue alterado (SHA-256 no coincide con el manifiesto firmado).")
    return manifest


def open_backup(
    enc_path: Path,
    sig_path: Path,
    out_path: Path,
    enc_key_path: Path,
    sign_pub_path: Path,
    expected_min_key_version: int = 1,
) -> dict:
    manifest = verify_backup(enc_path, sig_path, sign_pub_path, expected_min_key_version)
    blob = enc_path.read_bytes()
    header_len = len(MAGIC) + 16 + 32
    if not blob.startswith(MAGIC) or len(blob) < header_len:
        raise ValueError("Cabecera del backup cifrado inválida.")
    iv = blob[len(MAGIC) : len(MAGIC) + 16]
    tag = blob[len(MAGIC) + 16 : header_len]
    ciphertext = blob[header_len:]

    kv = int(manifest["key_version"])
    master = _load_enc_key(enc_key_path)
    enc_k, mac_k = _derive_subkeys(master, kv)
    aad = f"mednexo-pg-backup:v2:kv={kv}".encode("utf-8")
    expected_tag = hmac.new(mac_k, MAGIC + aad + iv + ciphertext, hashlib.sha256).digest()
    if not hmac.compare_digest(tag, expected_tag):
        raise ValueError("Fallo de autenticación HMAC-SHA256 al descifrar el backup.")

    plaintext = _run_openssl(
        ["enc", "-d", "-aes-256-ctr", "-K", enc_k.hex(), "-iv", iv.hex(), "-nopad"],
        input_bytes=ciphertext,
    )
    out_path.write_bytes(plaintext)
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description="Cifrado y firma de backups Postgres (SEC-14).")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_gen = sub.add_parser("keygen")
    p_gen.add_argument("--enc-key", type=Path, required=True)
    p_gen.add_argument("--sign-priv", type=Path, required=True)
    p_gen.add_argument("--sign-pub", type=Path, required=True)

    p_seal = sub.add_parser("seal")
    p_seal.add_argument("--in", dest="src", type=Path, required=True)
    p_seal.add_argument("--out", dest="dst", type=Path, required=True)
    p_seal.add_argument("--sig", type=Path, required=True)
    p_seal.add_argument("--enc-key", type=Path, required=True)
    p_seal.add_argument("--sign-priv", type=Path, required=True)
    p_seal.add_argument("--key-version", type=int, default=1)

    p_ver = sub.add_parser("verify")
    p_ver.add_argument("--in", dest="enc", type=Path, required=True)
    p_ver.add_argument("--sig", type=Path, required=True)
    p_ver.add_argument("--sign-pub", type=Path, required=True)
    p_ver.add_argument("--expected-min-key-version", type=int, default=1)

    p_open = sub.add_parser("open")
    p_open.add_argument("--in", dest="enc", type=Path, required=True)
    p_open.add_argument("--sig", type=Path, required=True)
    p_open.add_argument("--out", type=Path, required=True)
    p_open.add_argument("--enc-key", type=Path, required=True)
    p_open.add_argument("--sign-pub", type=Path, required=True)
    p_open.add_argument("--expected-min-key-version", type=int, default=1)

    args = parser.parse_args()
    try:
        if args.cmd == "keygen":
            generate_keys(args.enc_key, args.sign_priv, args.sign_pub)
        elif args.cmd == "seal":
            seal_backup(args.src, args.dst, args.sig, args.enc_key, args.sign_priv, args.key_version)
        elif args.cmd == "verify":
            verify_backup(args.enc, args.sig, args.sign_pub, args.expected_min_key_version)
        elif args.cmd == "open":
            open_backup(args.enc, args.sig, args.out, args.enc_key, args.sign_pub, args.expected_min_key_version)
    except Exception as exc:
        print(f"ERROR SEC-14: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
