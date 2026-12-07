#!/usr/bin/env python3
"""Guardarraíl offline del RAG: lock, clave pública, docs y binarios.

No usa red ni tokens. Se ejecuta en `make rag-check` y en CI.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LOCK = ROOT / "infra/rag/rag.lock.json"
PUBLIC_KEY = ROOT / "infra/rag/keys/rag_signing_public.pem"
DOCS = [
    ROOT / "docs/rag/README.md",
    ROOT / "docs/rag/artefactos-y-descarga.md",
    ROOT / "docs/rag/guia-integracion-offline.md",
    ROOT / "docs/rag/licencias-y-fuentes.md",
    ROOT / "docs/rag/pipeline-colab.md",
    ROOT / "configs/rag/README.md",
    ROOT / "AGENTS.md",
]
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
LINK_RE = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
FORBIDDEN_SUFFIXES = (
    ".onnx",
    ".npy",
    ".parquet",
    ".tar.gz",
    ".safetensors",
    ".pt",
    ".pth",
    ".pkl",
    ".npz",
)
FORBIDDEN_DB_SUFFIXES = (".db", ".sqlite", ".sqlite3")
FORBIDDEN_PREFIXES = ("infra/models/", "rag_artifacts/", "MaterialRAG/")


def fail(message: str) -> None:
    print(f"[rag-check] ✗ {message}", file=sys.stderr)
    raise SystemExit(1)


def check_lock() -> None:
    if not LOCK.is_file():
        fail(f"falta {LOCK.relative_to(ROOT)}")
    data = json.loads(LOCK.read_text(encoding="utf-8"))
    if data.get("schema") != 1:
        fail("el lock debe declarar schema 1")
    revision = data.get("revision")
    if not isinstance(revision, str) or not re.fullmatch(r"[0-9a-f]{40}", revision):
        fail("revision debe ser un commit SHA de 40 caracteres hex")
    if not data.get("hf_repo") or data.get("repo_type") != "dataset":
        fail("hf_repo/repo_type inválidos")

    versions = data.get("versions")
    if not isinstance(versions, dict) or not versions:
        fail("el lock no contiene versiones")
    latest = data.get("latest")
    if latest not in versions:
        fail(f"latest={latest!r} no está en versions")

    for version, info in versions.items():
        for field in ("release_dir", "manifest", "sha256sums"):
            if not isinstance(info.get(field), str) or not info[field]:
                fail(f"{version}: falta {field}")
        files = info.get("files")
        if not isinstance(files, dict) or not files:
            fail(f"{version}: no declara files")
        for path, meta in files.items():
            sha = str((meta or {}).get("sha256", ""))
            if not SHA256_RE.match(sha):
                fail(f"{version}: sha256 inválido para {path}")
            size = (meta or {}).get("bytes")
            if not isinstance(size, int) or size <= 0:
                fail(f"{version}: bytes inválido para {path}")
        profiles = info.get("profiles")
        if not isinstance(profiles, dict):
            fail(f"{version}: no declara profiles")
        for name, paths in profiles.items():
            if not isinstance(paths, list) or not paths:
                fail(f"{version}: el perfil {name} está vacío")
            for path in paths:
                if path not in files:
                    fail(f"{version}: el perfil {name} referencia {path} sin sha256")
        required = {
            "release": {"manifest.json", "SHA256SUMS", "rag_ligero.db"},
            "server": {"manifest.json", "SHA256SUMS", "rag_servidor_pgvector.jsonl.gz"},
            "mobile": {"manifest.json", "SHA256SUMS", "embeddings_chunks.npy"},
        }
        for name, expected in required.items():
            if name not in profiles:
                fail(f"{version}: falta el perfil {name}")
            keys = {Path(path).name for path in profiles[name]}
            missing = expected - keys
            if missing:
                fail(f"{version}: al perfil {name} le faltan {sorted(missing)}")


def check_public_key() -> None:
    if not PUBLIC_KEY.is_file():
        fail(f"falta {PUBLIC_KEY.relative_to(ROOT)}")
    text = PUBLIC_KEY.read_text(encoding="utf-8")
    if "BEGIN PUBLIC KEY" not in text or "END PUBLIC KEY" not in text:
        fail("la clave del RAG no es un PEM público")
    if "PRIVATE KEY" in text:
        fail("la clave del RAG parece privada; nunca debe versionarse")


def check_links() -> None:
    for doc in DOCS:
        if not doc.is_file():
            fail(f"falta el documento {doc.relative_to(ROOT)}")
        text = doc.read_text(encoding="utf-8")
        for target in LINK_RE.findall(text):
            target = target.split("#", 1)[0].strip()
            if not target or target.startswith(("http://", "https://", "mailto:")):
                continue
            candidate = (doc.parent / target).resolve()
            if not candidate.exists():
                fail(f"enlace roto en {doc.relative_to(ROOT)}: {target}")


def check_tracked_binaries() -> None:
    try:
        out = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "-z"],
            check=True,
            capture_output=True,
        ).stdout
    except (OSError, subprocess.CalledProcessError):
        print("[rag-check] - git no disponible; se omite el escaneo de binarios")
        return
    for raw in out.split(b"\0"):
        if not raw:
            continue
        path = raw.decode("utf-8")
        if path == "infra/models/.gitkeep":
            continue
        if path.startswith(FORBIDDEN_PREFIXES):
            fail(f"binario/dato de RAG versionado: {path}")
        if path.endswith(FORBIDDEN_SUFFIXES):
            fail(f"binario/dato de RAG versionado: {path}")
        if path.endswith(FORBIDDEN_DB_SUFFIXES) and Path(path).name.startswith("rag_"):
            fail(f"base RAG versionada: {path}")


def main() -> int:
    check_lock()
    check_public_key()
    check_links()
    check_tracked_binaries()
    print("[rag-check] ✓ lock, clave pública, enlaces y binarios OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
