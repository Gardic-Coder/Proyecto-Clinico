#!/usr/bin/env python3
"""Pipeline 100% offline y reproducible para generar los assets de marca MedNexo.

Genera y actualiza a partir del icono maestro local
(`apps/mobile/assets/branding/mednexo_logo.png`, 1024x1024):
  1. Play Store 512x512 (`apps/mobile/assets/branding/play_store_512.png`).
  2. PWA icons (`apps/mobile/web/favicon.png`, `Icon-192.png`, `Icon-512.png`,
     `Icon-maskable-192.png`, `Icon-maskable-512.png`, `apple-touch-icon.png`).
  3. iOS AppIcon (`apps/mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset/`)
     y LaunchImage (`LaunchImage.imageset/`).

No requiere acceso a red ni herramientas externas más allá de Python + Pillow.
Uso:
    python scripts/generate_brand_assets.py
    python scripts/generate_brand_assets.py --check
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[1]
MOBILE_DIR = REPO_ROOT / "apps" / "mobile"
MASTER_ICON = MOBILE_DIR / "assets" / "branding" / "mednexo_logo.png"

# Fondo de marca Clinical Teal (docs/design/brand-identity.md)
BRAND_BG_RGBA = (10, 90, 97, 255)


def make_square_icon(master: Image.Image, size: int) -> Image.Image:
    return master.resize((size, size), Image.Resampling.LANCZOS)


def make_maskable_icon(master: Image.Image, size: int) -> Image.Image:
    """Genera un icono maskable PWA con zona segura del 80%."""
    canvas = Image.new("RGBA", (size, size), BRAND_BG_RGBA)
    inner_size = int(round(size * 0.80))
    inner = master.resize((inner_size, inner_size), Image.Resampling.LANCZOS)
    offset = (size - inner_size) // 2
    canvas.paste(inner, (offset, offset), inner)
    return canvas


def generate_ios_appicon_contents() -> dict:
    entries = [
        ("20x20", "iphone", "2x", "Icon-App-20x20@2x.png"),
        ("20x20", "iphone", "3x", "Icon-App-20x20@3x.png"),
        ("29x29", "iphone", "2x", "Icon-App-29x29@2x.png"),
        ("29x29", "iphone", "3x", "Icon-App-29x29@3x.png"),
        ("40x40", "iphone", "2x", "Icon-App-40x40@2x.png"),
        ("40x40", "iphone", "3x", "Icon-App-40x40@3x.png"),
        ("60x60", "iphone", "2x", "Icon-App-60x60@2x.png"),
        ("60x60", "iphone", "3x", "Icon-App-60x60@3x.png"),
        ("20x20", "ipad", "1x", "Icon-App-20x20@1x.png"),
        ("20x20", "ipad", "2x", "Icon-App-20x20@2x.png"),
        ("29x29", "ipad", "1x", "Icon-App-29x29@1x.png"),
        ("29x29", "ipad", "2x", "Icon-App-29x29@2x.png"),
        ("40x40", "ipad", "1x", "Icon-App-40x40@1x.png"),
        ("40x40", "ipad", "2x", "Icon-App-40x40@2x.png"),
        ("76x76", "ipad", "1x", "Icon-App-76x76@1x.png"),
        ("76x76", "ipad", "2x", "Icon-App-76x76@2x.png"),
        ("83.5x83.5", "ipad", "2x", "Icon-App-83.5x83.5@2x.png"),
        ("1024x1024", "ios-marketing", "1x", "Icon-App-1024x1024@1x.png"),
    ]
    return {
        "images": [
            {
                "size": size,
                "idiom": idiom,
                "filename": filename,
                "scale": scale,
            }
            for size, idiom, scale, filename in entries
        ],
        "info": {"version": 1, "author": "mednexo-brand-pipeline"},
    }


def generate_ios_launch_contents() -> dict:
    return {
        "images": [
            {"idiom": "universal", "filename": "LaunchImage.png", "scale": "1x"},
            {"idiom": "universal", "filename": "LaunchImage@2x.png", "scale": "2x"},
            {"idiom": "universal", "filename": "LaunchImage@3x.png", "scale": "3x"},
        ],
        "info": {"version": 1, "author": "mednexo-brand-pipeline"},
    }


def expected_outputs() -> dict[Path, tuple[int, int, str]]:
    """Mapa de ruta destino -> (width, height, mode: 'square'|'maskable'|'rgb')."""
    web_dir = MOBILE_DIR / "web"
    web_icons = web_dir / "icons"
    ios_assets = MOBILE_DIR / "ios" / "Runner" / "Assets.xcassets"
    ios_appicon = ios_assets / "AppIcon.appiconset"
    ios_launch = ios_assets / "LaunchImage.imageset"

    targets: dict[Path, tuple[int, int, str]] = {
        # Play Store 512px
        MOBILE_DIR / "assets" / "branding" / "play_store_512.png": (512, 512, "rgb"),
        # PWA icons + favicon + Apple Touch Icon
        web_dir / "favicon.png": (48, 48, "square"),
        web_icons / "Icon-192.png": (192, 192, "square"),
        web_icons / "Icon-512.png": (512, 512, "square"),
        web_icons / "Icon-maskable-192.png": (192, 192, "maskable"),
        web_icons / "Icon-maskable-512.png": (512, 512, "maskable"),
        web_icons / "apple-touch-icon.png": (180, 180, "rgb"),
        # iOS AppIcon (sin canal alfa, requisito App Store)
        ios_appicon / "Icon-App-20x20@1x.png": (20, 20, "rgb"),
        ios_appicon / "Icon-App-20x20@2x.png": (40, 40, "rgb"),
        ios_appicon / "Icon-App-20x20@3x.png": (60, 60, "rgb"),
        ios_appicon / "Icon-App-29x29@1x.png": (29, 29, "rgb"),
        ios_appicon / "Icon-App-29x29@2x.png": (58, 58, "rgb"),
        ios_appicon / "Icon-App-29x29@3x.png": (87, 87, "rgb"),
        ios_appicon / "Icon-App-40x40@1x.png": (40, 40, "rgb"),
        ios_appicon / "Icon-App-40x40@2x.png": (80, 80, "rgb"),
        ios_appicon / "Icon-App-40x40@3x.png": (120, 120, "rgb"),
        ios_appicon / "Icon-App-60x60@2x.png": (120, 120, "rgb"),
        ios_appicon / "Icon-App-60x60@3x.png": (180, 180, "rgb"),
        ios_appicon / "Icon-App-76x76@1x.png": (76, 76, "rgb"),
        ios_appicon / "Icon-App-76x76@2x.png": (152, 152, "rgb"),
        ios_appicon / "Icon-App-83.5x83.5@2x.png": (167, 167, "rgb"),
        ios_appicon / "Icon-App-1024x1024@1x.png": (1024, 1024, "rgb"),
        # iOS LaunchImage
        ios_launch / "LaunchImage.png": (168, 168, "square"),
        ios_launch / "LaunchImage@2x.png": (336, 336, "square"),
        ios_launch / "LaunchImage@3x.png": (504, 504, "square"),
    }
    return targets


def main() -> int:
    parser = argparse.ArgumentParser(description="Genera o verifica assets de marca MedNexo.")
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verifica que todos los assets existan con las dimensiones esperadas sin sobrescribir.",
    )
    args = parser.parse_args()

    if not MASTER_ICON.exists():
        print(f"ERROR: falta el icono maestro {MASTER_ICON}", file=sys.stderr)
        return 1

    targets = expected_outputs()

    if args.check:
        errors: list[str] = []
        for path, (w, h, _mode) in targets.items():
            if not path.exists():
                errors.append(f"Falta asset: {path.relative_to(REPO_ROOT)}")
                continue
            with Image.open(path) as img:
                if img.size != (w, h):
                    errors.append(
                        f"Dimensión incorrecta en {path.relative_to(REPO_ROOT)}: "
                        f"esperado {(w, h)}, actual {img.size}"
                    )
        if errors:
            for err in errors:
                print(err, file=sys.stderr)
            return 1
        print(f"OK: {len(targets)} assets de marca verificados.")
        return 0

    master = Image.open(MASTER_ICON).convert("RGBA")

    for path, (w, h, mode) in targets.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        if mode == "maskable":
            out = make_maskable_icon(master, w)
        elif mode == "rgb":
            bg = Image.new("RGBA", (w, h), BRAND_BG_RGBA)
            resized = make_square_icon(master, w)
            bg.paste(resized, (0, 0), resized)
            out = bg.convert("RGB")
        else:
            out = make_square_icon(master, w)
        out.save(path, format="PNG", optimize=True)

    ios_assets = MOBILE_DIR / "ios" / "Runner" / "Assets.xcassets"
    appicon_json = ios_assets / "AppIcon.appiconset" / "Contents.json"
    appicon_json.parent.mkdir(parents=True, exist_ok=True)
    appicon_json.write_text(
        json.dumps(generate_ios_appicon_contents(), indent=2) + "\n",
        encoding="utf-8",
    )

    launch_json = ios_assets / "LaunchImage.imageset" / "Contents.json"
    launch_json.parent.mkdir(parents=True, exist_ok=True)
    launch_json.write_text(
        json.dumps(generate_ios_launch_contents(), indent=2) + "\n",
        encoding="utf-8",
    )

    print(f"Generados {len(targets)} assets PNG y metadatos iOS offline.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
