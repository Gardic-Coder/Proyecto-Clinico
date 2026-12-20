#!/usr/bin/env python3
"""Descarga y verifica los artefactos RAG publicados en Hugging Face.

Uso:
    python scripts/rag/fetch.py --profile release
    python scripts/rag/fetch.py --profile server
    python scripts/rag/fetch.py --verify-only

El repo de artefactos es privado: la descarga exige ``HF_TOKEN`` con permiso de
lectura. La verificación no necesita red ni token.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_LOCK = ROOT / "infra/rag/rag.lock.json"
DEFAULT_DEST = ROOT / "infra/models/rag"
PROFILES = ("release", "server", "mobile", "all")
SHA256_LEN = 64


class FetchError(RuntimeError):
    """Error controlado de descarga o verificación."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def load_lock(path: Path) -> dict[str, Any]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise FetchError(f"no existe el lock: {path}") from exc
    except json.JSONDecodeError as exc:
        raise FetchError(f"lock inválido ({path}): {exc}") from exc
    if not isinstance(data, dict) or data.get("schema") != 1:
        raise FetchError(f"lock con esquema no soportado: {path}")
    versions = data.get("versions")
    if not isinstance(versions, dict) or not versions:
        raise FetchError("el lock no contiene versiones")
    return data


def resolve_version(lock: dict[str, Any], version: str | None) -> tuple[str, dict[str, Any]]:
    versions: dict[str, Any] = lock["versions"]
    selected = version or lock.get("latest")
    if not selected or selected not in versions:
        disponibles = ", ".join(sorted(versions))
        raise FetchError(f"versión no encontrada: {selected!r} (disponibles: {disponibles})")
    data = versions[selected]
    if not isinstance(data, dict) or "files" not in data:
        raise FetchError(f"la versión {selected} no declara archivos")
    return selected, data


def profile_paths(version_data: dict[str, Any], profile: str) -> list[str]:
    profiles = version_data.get("profiles") or {}
    if profile == "all":
        paths: list[str] = []
        for name in ("release", "server", "mobile"):
            for path in profiles.get(name, []):
                if path not in paths:
                    paths.append(path)
        if not paths:
            raise FetchError("el lock no define perfiles de descarga")
        return paths
    if profile not in profiles:
        raise FetchError(f"perfil no encontrado: {profile!r}")
    return list(profiles[profile])


def expected_sha(version_data: dict[str, Any], path: str) -> str:
    entry = version_data.get("files", {}).get(path)
    if not isinstance(entry, dict) or not entry.get("sha256"):
        raise FetchError(f"el lock no fija sha256 para {path}")
    sha = str(entry["sha256"])
    if len(sha) != SHA256_LEN or any(c not in "0123456789abcdef" for c in sha):
        raise FetchError(f"sha256 inválido en el lock para {path}")
    return sha


def expected_bytes(version_data: dict[str, Any], path: str) -> int | None:
    entry = version_data.get("files", {}).get(path) or {}
    size = entry.get("bytes")
    return int(size) if isinstance(size, int) else None


def load_dotenv_token() -> None:
    """Carga HF_TOKEN desde .env si no está ya en el entorno."""
    if os.environ.get("HF_TOKEN"):
        return
    env_path = ROOT / ".env"
    if not env_path.is_file():
        return
    for line in env_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("export "):
            line = line[len("export ") :].strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if key in ("HF_TOKEN", "HF_RAG_REPO") and key not in os.environ:
            os.environ[key] = value.strip().strip('"').strip("'")


def download_files(
    lock: dict[str, Any],
    version_data: dict[str, Any],
    paths: list[str],
    dest: Path,
) -> int:
    token = os.environ.get("HF_TOKEN")
    if not token:
        raise FetchError(
            "define HF_TOKEN con permiso de lectura sobre "
            f"{lock['hf_repo']} antes de descargar"
        )
    try:
        from huggingface_hub import hf_hub_download
    except ImportError as exc:  # pragma: no cover - depende del entorno
        raise FetchError(
            "falta huggingface_hub; ejecuta `make rag-fetch` para crear el venv aislado"
        ) from exc

    repo_id = str(lock["hf_repo"])
    revision = str(lock["revision"])
    repo_type = str(lock.get("repo_type", "dataset"))
    downloaded = 0

    for path in paths:
        target = dest / path
        sha = expected_sha(version_data, path)
        if target.is_file() and sha256_file(target) == sha:
            print(f"[rag] ya presente: {path}")
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        print(f"[rag] descargando {path}")
        try:
            hf_hub_download(
                repo_id=repo_id,
                filename=path,
                revision=revision,
                repo_type=repo_type,
                token=token,
                local_dir=str(dest),
            )
        except Exception as exc:  # noqa: BLE001 - mensaje accionable sin filtrar el token
            raise FetchError(f"no se pudo descargar {path} de {repo_id}: {exc}") from exc
        downloaded += 1

    return downloaded


def verify_files(dest: Path, version_data: dict[str, Any], paths: list[str]) -> list[str]:
    errors: list[str] = []
    for path in paths:
        target = dest / path
        if not target.is_file():
            errors.append(f"falta {path}")
            continue
        actual = sha256_file(target)
        expected = expected_sha(version_data, path)
        if actual != expected:
            errors.append(f"sha256 distinto en {path}: {actual} != {expected}")
            continue
        size = expected_bytes(version_data, path)
        if size is not None and target.stat().st_size != size:
            errors.append(
                f"tamaño distinto en {path}: {target.stat().st_size} != {size}"
            )
    return errors


def verify_sha256sums(dest: Path, version_data: dict[str, Any]) -> list[str]:
    release_dir = dest / str(version_data["release_dir"])
    sums_path = dest / str(version_data["sha256sums"])
    if not sums_path.is_file():
        return [f"falta {version_data['sha256sums']}"]

    errors: list[str] = []
    for line in sums_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        parts = line.split()
        if len(parts) != 2:
            errors.append(f"línea inválida en SHA256SUMS: {line!r}")
            continue
        expected, filename = parts
        target = release_dir / filename
        if not target.is_file():
            errors.append(f"falta {filename} (listado en SHA256SUMS)")
            continue
        actual = sha256_file(target)
        if actual != expected:
            errors.append(f"SHA256SUMS no coincide para {filename}: {actual} != {expected}")
        lock_sha = version_data.get("files", {}).get(
            f"{version_data['release_dir']}/{filename}", {}
        ).get("sha256")
        if lock_sha and expected != lock_sha:
            errors.append(
                f"SHA256SUMS y lock discrepan para {filename}: {expected} != {lock_sha}"
            )
    return errors


def verify_manifest(dest: Path, version_data: dict[str, Any], public_key: Path) -> list[str]:
    manifest_path = dest / str(version_data["manifest"])
    if not manifest_path.is_file():
        return [f"falta {version_data['manifest']}"]
    if not public_key.is_file():
        return [f"falta la clave pública {public_key}"]

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    errors: list[str] = []

    try:
        from cryptography.exceptions import InvalidSignature
        from cryptography.hazmat.primitives.serialization import load_pem_public_key
    except ImportError:
        return [
            "falta cryptography; ejecuta `make rag-fetch` para crear el venv aislado"
        ]

    signature_b64 = manifest.get("signature_ed25519")
    if not isinstance(signature_b64, str) or not signature_b64:
        return ["el manifiesto no contiene signature_ed25519"]

    unsigned = {k: v for k, v in manifest.items() if k != "signature_ed25519"}
    canonical = json.dumps(
        unsigned, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")
    try:
        key = load_pem_public_key(public_key.read_bytes())
        key.verify(base64.b64decode(signature_b64), canonical)
    except InvalidSignature:
        return ["firma Ed25519 inválida: el manifiesto no es el publicado"]
    except Exception as exc:  # noqa: BLE001 - se reporta sin filtrar detalles sensibles
        return [f"no se pudo verificar la firma Ed25519: {exc}"]

    if manifest.get("version") != version_data.get("version"):
        errors.append(
            f"manifiesto.version={manifest.get('version')!r} != lock {version_data.get('version')!r}"
        )

    for field in ("min_app", "platforms", "pwa_uses_server"):
        if field in version_data and manifest.get(field) != version_data[field]:
            errors.append(
                f"manifiesto.{field}={manifest.get(field)!r} != lock {version_data[field]!r}"
            )

    counts = version_data.get("counts") or {}
    for name, value in counts.items():
        if (manifest.get("counts") or {}).get(name) != value:
            errors.append(
                f"manifiesto.counts.{name}={manifest.get('counts', {}).get(name)!r} != lock {value!r}"
            )

    artifacts = manifest.get("artifacts") or {}
    tarball = artifacts.get("rag_ligero_tarball") or {}
    lock_tarball = version_data.get("files", {}).get(
        f"{version_data['release_dir']}/rag_ligero_v0.1.0.tar.gz", {}
    )
    if tarball.get("sha256") and lock_tarball.get("sha256"):
        if tarball["sha256"] != lock_tarball["sha256"]:
            errors.append("el sha256 del tarball no coincide entre manifiesto y lock")
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lock", type=Path, default=DEFAULT_LOCK)
    parser.add_argument("--version", default=None, help="versión del release (p. ej. 0.1.0)")
    parser.add_argument(
        "--profile",
        choices=PROFILES,
        default="release",
        help="conjunto de artefactos a descargar",
    )
    parser.add_argument("--dest", type=Path, default=DEFAULT_DEST)
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="no descarga; solo verifica lo que ya está en --dest",
    )
    args = parser.parse_args(argv)

    try:
        lock = load_lock(args.lock)
        version, version_data = resolve_version(lock, args.version)
        version_data = {**version_data, "version": version}
        paths = profile_paths(version_data, args.profile)
        public_key = ROOT / str(lock.get("public_key", version_data.get("public_key", "")))

        if not args.verify_only:
            load_dotenv_token()
            downloaded = download_files(lock, version_data, paths, args.dest)
            print(f"[rag] {downloaded} archivo(s) descargado(s) en {args.dest}")

        errors = verify_files(args.dest, version_data, paths)
        errors.extend(verify_sha256sums(args.dest, version_data))
        errors.extend(verify_manifest(args.dest, version_data, public_key))

        if errors:
            for error in errors:
                print(f"[rag] ✗ {error}", file=sys.stderr)
            return 1

        print(
            f"[rag] ✓ versión {version} verificada "
            f"(perfil {args.profile}, {len(paths)} archivos) en {args.dest}"
        )
        return 0
    except FetchError as exc:
        print(f"[rag] ✗ {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
