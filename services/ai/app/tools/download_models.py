"""Descarga los modelos al volumen /models (no van dentro de la imagen)."""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

from ..core.config import settings
from ..core.models import load_manifest, verify_embeddings, verify_whisper

EMBEDDING_KINDS = ("mobile", "server")


def _download_whisper(target: Path, manifest: dict) -> int:
    expected = manifest["whisper"]["files"]
    missing = [name for name in expected if not (target / name).is_file()]
    if not missing:
        print(f"[models] whisper ya presente en {target}")
        return 0

    from huggingface_hub import snapshot_download

    target.mkdir(parents=True, exist_ok=True)
    print(
        f"[models] descargando whisper {manifest['whisper']['repo']}@"
        f"{manifest['whisper']['revision'][:12]} en {target}"
    )
    snapshot_download(
        repo_id=manifest["whisper"]["repo"],
        revision=manifest["whisper"]["revision"],
        local_dir=str(target),
    )
    return 0


def _download_embeddings(kind: str, base_dir: Path, manifest: dict) -> int:
    info = manifest["embeddings"][kind]
    target = base_dir / kind
    expected = info["files"]
    missing = [name for name in expected if not (target / name).is_file()]
    if not missing:
        print(f"[models] embeddings {kind} ya presente en {target}")
        return 0

    from huggingface_hub import snapshot_download

    target.mkdir(parents=True, exist_ok=True)
    print(
        f"[models] descargando embeddings {kind}: {info['repo']}@"
        f"{info['revision'][:12]} en {target}"
    )
    snapshot_download(
        repo_id=info["repo"],
        revision=info["revision"],
        allow_patterns=list(expected),
        local_dir=str(target),
    )
    return 0


def _run_embeddings(kinds: tuple[str, ...], manifest: dict) -> int:
    base_dir = Path(settings.embeddings_dir)
    for kind in kinds:
        if _download_embeddings(kind, base_dir, manifest) != 0:
            return 1

    errors: list[str] = []
    for kind in kinds:
        errors.extend(verify_embeddings(base_dir / kind, kind, manifest))
    if errors:
        for error in errors:
            print(f"[models] ✗ {error}", file=sys.stderr)
        return 1
    for kind in kinds:
        print(f"[models] embeddings {kind} verificados en {base_dir / kind}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--embeddings",
        choices=(*EMBEDDING_KINDS, "all"),
        default=None,
        help="descarga solo los modelos de embeddings indicados",
    )
    args = parser.parse_args(argv)

    manifest = load_manifest()

    if args.embeddings:
        kinds = EMBEDDING_KINDS if args.embeddings == "all" else (args.embeddings,)
        return _run_embeddings(kinds, manifest)

    target = Path(
        settings.whisper_model_dir or f"/models/whisper-{settings.whisper_model}"
    )

    if _download_whisper(target, manifest) != 0:
        return 1

    errors = verify_whisper(target, manifest)
    if errors:
        for error in errors:
            print(f"[models] ✗ {error}", file=sys.stderr)
        return 1
    print(f"[models] whisper verificado en {target}")

    print("[models] verificando spaCy…")
    import spacy

    spacy.load(settings.spacy_model)
    print(f"[models] spaCy ok: {settings.spacy_model}")

    print("[models] verificando tesseract…")
    out = subprocess.run(
        [settings.tesseract_cmd, "--version"], capture_output=True, text=True
    )
    if out.returncode != 0:
        print("[models] tesseract no disponible", file=sys.stderr)
        return 1
    print(f"[models] {out.stdout.splitlines()[0]}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
