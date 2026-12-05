"""Descarga e instala el modelo spaCy verificando su SHA-256."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path
from urllib.parse import urlparse

from ..core.models import load_manifest, sha256_file


def install(manifest_path: Path | None = None) -> int:
    manifest = load_manifest(manifest_path)
    model = manifest["spacy"]["es_core_news_md"]
    url = model["url"]
    expected = model["sha256"]

    parsed = urlparse(url)
    if parsed.scheme != "https":
        print(f"✗ URL de modelo no HTTPS: {url}", file=sys.stderr)
        return 1

    with tempfile.TemporaryDirectory(prefix="mednexo-spacy-") as tmp:
        filename = Path(parsed.path).name or "model.whl"
        wheel = Path(tmp) / filename
        print(f"Descargando modelo spaCy desde {url}", file=sys.stderr)
        # URL validada arriba: solo https.
        with urllib.request.urlopen(url, timeout=120) as response:  # nosec B310
            with wheel.open("wb") as fh:
                shutil.copyfileobj(response, fh)

        actual = sha256_file(wheel)
        if actual != expected:
            print(
                "✗ checksum del modelo spaCy distinto: "
                f"esperado {expected}, obtenido {actual}",
                file=sys.stderr,
            )
            return 1

        subprocess.run(
            [
                sys.executable,
                "-m",
                "pip",
                "install",
                "--no-cache-dir",
                "--no-deps",
                str(wheel),
            ],
            check=True,
        )
    print("✓ Modelo spaCy verificado e instalado.")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Instala el modelo spaCy verificado")
    parser.add_argument("--manifest", type=Path, default=None)
    args = parser.parse_args(argv)
    return install(args.manifest)


if __name__ == "__main__":
    raise SystemExit(main())
