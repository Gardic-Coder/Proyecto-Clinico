#!/usr/bin/env python3
"""Genera el manifiesto `latest.json` para actualizaciones OTA Android en
GitHub Releases (`Gardic-Coder/mednexo-releases`).

Uso:
  python3 scripts/generate_ota_manifest.py \
    --apk apps/mobile/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk \
    --version 0.2.0 \
    --build 3 \
    --tag v0.2.0 \
    --repo Gardic-Coder/mednexo-releases \
    --notes "Primera beta cerrada con libreta simplificada y OTA Android" \
    --out dist/latest.json
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
from pathlib import Path


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(description="Genera latest.json para OTA Android")
    parser.add_argument("--apk", required=True, help="Ruta al archivo .apk compilado")
    parser.add_argument("--version", required=True, help="versionName (ej. 0.2.0)")
    parser.add_argument("--build", required=True, type=int, help="buildNumber / versionCode (ej. 3)")
    parser.add_argument("--tag", required=True, help="Tag del GitHub Release (ej. v0.2.0)")
    parser.add_argument("--repo", default="Gardic-Coder/mednexo-releases", help="Repositorio público owner/name")
    parser.add_argument("--apk-name", default=None, help="Nombre del asset APK en el Release")
    parser.add_argument("--notes", default="", help="Notas breves de la versión")
    parser.add_argument("--out", required=True, help="Ruta de salida para latest.json")
    args = parser.parse_args()

    apk_path = Path(args.apk)
    if not apk_path.is_file():
        raise SystemExit(f"APK no encontrado: {apk_path}")

    asset_name = args.apk_name or apk_path.name
    apk_url = f"https://github.com/{args.repo}/releases/download/{args.tag}/{asset_name}"
    digest = sha256_file(apk_path)

    manifest = {
        "versionName": args.version,
        "buildNumber": args.build,
        "apkUrl": apk_url,
        "sha256": digest,
        "releaseNotes": args.notes.replace("\\n", "\n").strip(),
        "publishedAt": dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat(),
    }

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Manifiesto OTA generado en {out_path} (SHA-256: {digest[:16]}...)")


if __name__ == "__main__":
    main()
