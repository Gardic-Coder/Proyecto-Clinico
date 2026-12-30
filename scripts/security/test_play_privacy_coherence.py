#!/usr/bin/env python3
"""Valida coherencia de Privacy Policy, Data Safety y Play Store Listing (#38)."""

from __future__ import annotations

import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def main() -> int:
    privacy_html = (ROOT / "apps" / "api" / "internal" / "httpapi" / "privacy.html").read_text(encoding="utf-8")
    data_safety = (ROOT / "docs" / "play" / "data-safety.md").read_text(encoding="utf-8")
    listing = (ROOT / "docs" / "play" / "store-listing.md").read_text(encoding="utf-8")

    # 1. Prohibido afirmar "Cero PII Clínica en Servidor" cuando hay IA de servidor.
    for name, text in [("privacy.html", privacy_html), ("data-safety.md", data_safety)]:
        assert "Cero PII Clínica en Servidor" not in text, f"{name} hace afirmación prohibida"

    # 2. Declaraciones obligatorias en privacy.html (incluyendo Google email, compras y DLC)
    for snippet in [
        "Zero-Knowledge",
        "IA de servidor",
        "seudonimiz",
        "Media transitoria",
        "PWA",
        "Safari",
        "anonimización matemática",
        "DELETE /v1/me",
        "TEE",
        "Google",
        "DLC",
    ]:
        assert snippet in privacy_html, f"Falta '{snippet}' en privacy.html"

    # 3. Coherencia Data Safety (Play + PWA + App Store + revisión legal)
    for snippet in [
        "cuenta de Google: email",
        "Texto clínico seudonimizado",
        "TEE/ZDR",
        "Media transitoria",
        "Zero-Knowledge",
        "Offline Plus",
        "DELETE /v1/me",
        "Revisión legal externa",
    ]:
        assert snippet in data_safety, f"Falta '{snippet}' en docs/play/data-safety.md"

    # 4. Límites de caracteres de Play Store en store-listing.md
    title_es = "MedNexo — Notas Clínicas"
    short_es = "Documentación clínica local-first, plantillas, libreta y cifrado extremo."
    title_en = "MedNexo — Clinical Notes"
    short_en = "Local-first clinical documentation with templates, calculators & E2E encryption."
    assert len(title_es) <= 30 and title_es in listing
    assert len(short_es) <= 80 and short_es in listing
    assert len(title_en) <= 30 and title_en in listing
    assert len(short_en) <= 80 and short_en in listing

    # 5. Icono Play Store 512x512 presente y dimensiones exactas
    icon_path = ROOT / "apps" / "mobile" / "assets" / "branding" / "play_store_512.png"
    assert icon_path.exists(), "Falta play_store_512.png"
    hdr = icon_path.read_bytes()[:24]
    w, h = struct.unpack(">II", hdr[16:24])
    assert (w, h) == (512, 512), f"Dimensión inesperada de play_store_512.png: {(w, h)}"

    print("✓ Coherencia de Privacy Policy, Data Safety y Play Listing (#38) OK.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
