#!/usr/bin/env python3
"""Gate comercial fail-closed para el registro RAG de producción (#288 / ADR 0020).

Verifica sin dependencias externas que `configs/rag/sources.production.yaml`
contiene únicamente fuentes con `allowed_use: commercial_ok`, licencias
comerciales permitidas (cero NC, ND o PROPRIETARY), `contains_phi: false` y
hashes SHA-256 válidos. También verifica que `ATTRIBUTIONS.production.md` esté
sincronizado con todas las fuentes comerciales.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PROD_REGISTRY = ROOT / "configs/rag/sources.production.yaml"
INTERNAL_REGISTRY = ROOT / "configs/rag/sources.yaml"
ATTRIBUTIONS_MD = ROOT / "docs/rag/ATTRIBUTIONS.production.md"

ALLOWED_COMMERCIAL_LICENSES = {
    "CC0-1.0",
    "PUBLIC-DOMAIN",
    "CC-BY-3.0-IGO",
    "CC-BY-4.0",
    "CC-BY-SA-4.0",
    "OGL-UK-3.0",
    "WRITTEN-PERMISSION",
}
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")


def parse_sources_yaml(path: Path) -> list[dict[str, str]]:
    """Parser ligero de bloques `sources:` en YAML sin depender de PyYAML."""
    lines = path.read_text(encoding="utf-8").splitlines()
    entries: list[dict[str, str]] = []
    current: dict[str, str] | None = None
    in_sources = False

    for raw in lines:
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped == "sources:":
            in_sources = True
            continue
        if not in_sources:
            continue
        if stripped.startswith("- "):
            if current is not None:
                entries.append(current)
            current = {}
            rest = stripped[2:].strip()
            if ":" in rest:
                k, v = rest.split(":", 1)
                current[k.strip()] = v.strip().strip('"').strip("'")
        elif current is not None and ":" in stripped:
            k, v = stripped.split(":", 1)
            current[k.strip()] = v.strip().strip('"').strip("'")

    if current is not None:
        entries.append(current)
    return entries


def validate_commercial_entries(entries: list[dict[str, str]]) -> list[str]:
    errors: list[str] = []
    if not entries:
        return ["el registro comercial no contiene fuentes"]

    seen_ids: set[str] = set()
    for e in entries:
        doc_id = e.get("doc_id", "<sin-id>")
        if doc_id in seen_ids:
            errors.append(f"{doc_id}: doc_id duplicado")
        seen_ids.add(doc_id)

        allowed_use = e.get("allowed_use", "")
        if allowed_use != "commercial_ok":
            errors.append(f"{doc_id}: allowed_use={allowed_use!r} rechazado en perfil production")

        lic = e.get("license", "").upper()
        if "NC" in lic or "ND" in lic or "PROPRIETARY" in lic or lic not in ALLOWED_COMMERCIAL_LICENSES:
            errors.append(f"{doc_id}: licencia {lic!r} no admitida para uso comercial")

        if e.get("contains_phi", "").lower() != "false":
            errors.append(f"{doc_id}: contains_phi debe ser false")

        sha = e.get("sha256", "")
        if not SHA256_RE.match(sha):
            errors.append(f"{doc_id}: sha256 inválido ({sha!r})")

        if not e.get("attribution", "").strip():
            errors.append(f"{doc_id}: falta attribution obligatoria")

    return errors


def check_attributions(entries: list[dict[str, str]], doc_path: Path) -> list[str]:
    if not doc_path.is_file():
        return [f"falta {doc_path.relative_to(ROOT)}"]
    text = doc_path.read_text(encoding="utf-8")
    missing = [e["doc_id"] for e in entries if e["doc_id"] not in text]
    if missing:
        return [f"ATTRIBUTIONS.production.md no incluye: {', '.join(missing)}"]
    for forbidden in ("PROPRIETARY", "non_commercial_only", "ATLS 10", "Bates 12", "Farreras-Rozman"):
        if forbidden in text:
            return [f"ATTRIBUTIONS.production.md contiene referencia no comercial prohibida: {forbidden}"]
    return []


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--selftest", action="store_true", help="Verifica que el registro v0.1.0 falla el gate production")
    args = parser.parse_args()

    prod_entries = parse_sources_yaml(PROD_REGISTRY)
    errs = validate_commercial_entries(prod_entries) + check_attributions(prod_entries, ATTRIBUTIONS_MD)
    if errs:
        for msg in errs:
            print(f"[rag-commercial-gate] ✗ {msg}", file=sys.stderr)
        return 1

    print(f"[rag-commercial-gate] ✓ perfil production OK ({len(prod_entries)} fuentes 100% commercial_ok, 0 NC/PROPRIETARY).")

    if args.selftest:
        internal_entries = parse_sources_yaml(INTERNAL_REGISTRY)
        internal_errs = validate_commercial_entries(internal_entries)
        if not internal_errs:
            print("[rag-commercial-gate] ✗ selftest falló: el registro v0.1.0 debía ser rechazado", file=sys.stderr)
            return 1
        print(f"[rag-commercial-gate] ✓ selftest fail-closed OK (v0.1.0 bloqueado con {len(internal_errs)} violaciones comerciales).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
