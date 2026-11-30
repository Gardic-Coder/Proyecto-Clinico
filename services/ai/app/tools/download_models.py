"""Descarga los modelos al volumen /models (no van dentro de la imagen)."""

from __future__ import annotations

import os
import subprocess
import sys

from ..core.config import settings


def main() -> int:
    target = settings.whisper_model_dir or f"/models/whisper-{settings.whisper_model}"

    if os.path.isdir(target) and os.listdir(target):
        print(f"[models] whisper ya presente en {target}")
    else:
        from faster_whisper.utils import download_model

        os.makedirs(target, exist_ok=True)
        print(f"[models] descargando whisper '{settings.whisper_model}' en {target}")
        download_model(settings.whisper_model, output_dir=target)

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
