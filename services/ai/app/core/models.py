"""Verificación de los modelos descargados contra checksums fijados.

Los modelos de IA se descargan fuera de la imagen (Whisper) o durante el build
(RapidOCR). Este módulo compara los archivos con `models.lock.json` para fallar
cerrado si el proveedor cambia el contenido o falta un archivo.

Uso:
    python -m app.core.models check
    python -m app.core.models whisper --dir /models/whisper-small
    python -m app.core.models rapidocr
    python -m app.core.models spacy-wheel --file /tmp/es_core_news_md.whl
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

MANIFEST_NAME = "models.lock.json"
_SHA256_RE = re.compile(r"^[0-9a-f]{64}$")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def default_manifest_path() -> Path:
    return Path(__file__).resolve().parents[2] / MANIFEST_NAME


def load_manifest(path: Path | None = None) -> dict[str, Any]:
    manifest_path = path or default_manifest_path()
    with manifest_path.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict) or data.get("version") != 1:
        raise ValueError(f"manifiesto de modelos inválido: {manifest_path}")
    return data


def verify_files(
    base_dir: Path, expected: dict[str, str], label: str
) -> list[str]:
    errors: list[str] = []
    for name, expected_hash in expected.items():
        path = base_dir / name
        if not path.is_file():
            errors.append(f"{label}: falta {path}")
            continue
        actual = sha256_file(path)
        if actual != expected_hash:
            errors.append(
                f"{label}: checksum distinto para {name} "
                f"(esperado {expected_hash}, obtenido {actual})"
            )
    return errors


def verify_whisper(
    base_dir: Path, manifest: dict[str, Any] | None = None
) -> list[str]:
    data = manifest or load_manifest()
    return verify_files(base_dir, data["whisper"]["files"], "whisper")


def verify_rapidocr(
    base_dir: Path, manifest: dict[str, Any] | None = None
) -> list[str]:
    data = manifest or load_manifest()
    return verify_files(base_dir, data["rapidocr"]["models"], "rapidocr")


def verify_embeddings(
    base_dir: Path, kind: str, manifest: dict[str, Any] | None = None
) -> list[str]:
    """Verifica los archivos ONNX/tokenizer de un modelo de embeddings."""
    data = manifest or load_manifest()
    try:
        expected = data["embeddings"][kind]["files"]
    except KeyError as exc:
        raise ValueError(f"modelo de embeddings desconocido: {kind}") from exc
    return verify_files(base_dir, expected, f"embeddings-{kind}")


def verify_spacy_wheel(
    wheel: Path, manifest: dict[str, Any] | None = None
) -> list[str]:
    data = manifest or load_manifest()
    expected = data["spacy"]["es_core_news_md"]["sha256"]
    if not wheel.is_file():
        return [f"spacy: falta {wheel}"]
    actual = sha256_file(wheel)
    if actual != expected:
        return [
            f"spacy: checksum distinto para {wheel.name} "
            f"(esperado {expected}, obtenido {actual})"
        ]
    return []


def validate_manifest(manifest: dict[str, Any]) -> list[str]:
    errors: list[str] = []
    checks = {
        "spacy.es_core_news_md.sha256": manifest.get("spacy", {})
        .get("es_core_news_md", {})
        .get("sha256"),
        "whisper.revision": manifest.get("whisper", {}).get("revision"),
    }
    embeddings = manifest.get("embeddings", {})
    for kind in ("mobile", "server"):
        checks[f"embeddings.{kind}.revision"] = embeddings.get(kind, {}).get("revision")
    for key, value in checks.items():
        if not isinstance(value, str) or not value:
            errors.append(f"manifiesto: falta {key}")

    hashes: list[tuple[str, Any]] = [
        ("spacy.es_core_news_md.sha256", checks["spacy.es_core_news_md.sha256"])
    ]
    for name, value in manifest.get("whisper", {}).get("files", {}).items():
        hashes.append((f"whisper.files.{name}", value))
    for name, value in manifest.get("rapidocr", {}).get("models", {}).items():
        hashes.append((f"rapidocr.models.{name}", value))
    for kind in ("mobile", "server"):
        for name, value in embeddings.get(kind, {}).get("files", {}).items():
            hashes.append((f"embeddings.{kind}.files.{name}", value))

    for key, value in hashes:
        if not isinstance(value, str) or not _SHA256_RE.match(value):
            errors.append(f"manifiesto: {key} no es un SHA-256 válido")
    return errors


def _rapidocr_models_dir() -> Path:
    import rapidocr

    return Path(rapidocr.__file__).resolve().parent / "models"


def _print_errors(errors: list[str], label: str) -> int:
    if not errors:
        print(f"✓ {label} verificado")
        return 0
    for error in errors:
        print(f"✗ {error}", file=sys.stderr)
    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verifica modelos contra checksums")
    parser.add_argument("--manifest", type=Path, default=None)
    sub = parser.add_subparsers(dest="command", required=True)

    p_check = sub.add_parser("check", help="valida la estructura del manifiesto")
    p_check.set_defaults(command="check")

    p_whisper = sub.add_parser("whisper", help="verifica el modelo Whisper")
    p_whisper.add_argument("--dir", type=Path, required=True)

    p_rapidocr = sub.add_parser("rapidocr", help="verifica los ONNX de RapidOCR")
    p_rapidocr.add_argument("--dir", type=Path, default=None)

    p_spacy = sub.add_parser("spacy-wheel", help="verifica la rueda de spaCy")
    p_spacy.add_argument("--file", type=Path, required=True)

    args = parser.parse_args(argv)
    manifest = load_manifest(args.manifest)

    if args.command == "check":
        return _print_errors(validate_manifest(manifest), "manifiesto")
    if args.command == "whisper":
        return _print_errors(verify_whisper(args.dir, manifest), "whisper")
    if args.command == "rapidocr":
        return _print_errors(
            verify_rapidocr(args.dir or _rapidocr_models_dir(), manifest), "rapidocr"
        )
    if args.command == "spacy-wheel":
        return _print_errors(verify_spacy_wheel(args.file, manifest), "spacy")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
