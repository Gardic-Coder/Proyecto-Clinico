#!/usr/bin/env python3
"""Audita la cobertura de ML Kit Entity Extraction sobre el corpus PII.

El spike #209 debe decidir si `google_mlkit_entity_extraction` sirve como
tercera capa del filtro PII en español. La API solo emite un conjunto cerrado
de entidades; este script calcula, por tipo y por slice, cuántos spans del
ground truth podría cubrir **como máximo** si su precisión fuese perfecta.

No es una medición de recall real: es el techo de recall alcanzable por
construcción. Un techo < 1 demuestra que la API no puede cumplir sola el
objetivo de 0 fugas, independientemente de su calidad de inferencia.

Referencias (consultadas 2026-12-06):
- https://developers.google.com/ml-kit/language/entity-extraction
- https://developers.google.com/ml-kit/language/entity-extraction/android
- https://developers.google.com/ml-kit/tips/installation-paths
"""

from __future__ import annotations

import argparse
import glob
import json
import os
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))

# Tipos de entidad que la API puede devolver y su equivalente PII local.
SUPPORTED_PII_TYPES = {
    "DIRECCION": "address",
    "FECHA": "dateTime",
    "EMAIL": "email",
    "TELEFONO": "phone",
}

# Ground-truth del corpus que la API no puede emitir con ningún idioma.
UNSUPPORTED_REASON = {
    "PERSON": "no existe un tipo PERSON en la API",
    "ORG": "no existe un tipo organización en la API",
    "CEDULA": "no existe un tipo documento nacional; paymentCard/IBAN no aplican",
    "ID": "no existe un tipo número de historia clínica",
    "LOC": "no existe un tipo lugar aislado; address no cubre topónimos",
}

SLICES = {
    "narrative": "narrativa",
    "table": "tabla",
    "dictation": "dictado",
    "ocr_text": "OCR/tabla",
}

DEFAULT_DIRS = (
    os.path.join(HERE, "fixtures", "mlkit_entity"),
    os.path.join(HERE, "fixtures", "deid"),
    os.path.join(HERE, "fixtures", "deid_hard"),
)


def load_cases(dirs: list[str]) -> list[dict]:
    cases = []
    for directory in dirs:
        if not os.path.isdir(directory):
            continue
        for path in sorted(glob.glob(os.path.join(directory, "*.json"))):
            with open(path, encoding="utf-8") as fh:
                case = json.load(fh)
            case["_source"] = os.path.relpath(path, os.path.join(HERE, ".."))
            cases.append(case)
    return cases


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dir", action="append", dest="dirs", default=None,
                        help="Directorio de fixtures (repetible).")
    parser.add_argument("--out", default=os.path.join(HERE, "results", "mlkit-entity-coverage.json"))
    args = parser.parse_args()
    dirs = args.dirs or list(DEFAULT_DIRS)

    cases = load_cases(dirs)
    if not cases:
        print("[mlkit_entity_coverage] no hay fixtures; ejecuta `make bench-dataset`", flush=True)
        return 1

    by_type: dict[str, dict[str, int]] = defaultdict(lambda: {"gt": 0, "supported": 0})
    by_slice: dict[str, dict[str, int]] = defaultdict(lambda: {"gt": 0, "supported": 0, "cases": 0})
    by_slice_type: dict[str, dict[str, dict[str, int]]] = defaultdict(
        lambda: defaultdict(lambda: {"gt": 0, "supported": 0})
    )
    unsupported_values: list[dict] = []

    for case in cases:
        slice_name = SLICES.get(case.get("kind", ""), case.get("kind", "otro"))
        stats_slice = by_slice[slice_name]
        stats_slice["cases"] += 1
        for span in case.get("spans", []):
            typ = span["type"]
            supported = typ in SUPPORTED_PII_TYPES
            for bucket in (by_type[typ], stats_slice, by_slice_type[slice_name][typ]):
                bucket["gt"] += 1
                if supported:
                    bucket["supported"] += 1
            if not supported:
                unsupported_values.append(
                    {
                        "case": case["id"],
                        "source": case["_source"],
                        "slice": slice_name,
                        "type": typ,
                        "value": span.get("value", ""),
                        "reason": UNSUPPORTED_REASON.get(typ, "tipo no cubierto por la API"),
                    }
                )

    def ratio(supported: int, gt: int) -> float:
        return supported / gt if gt else 0.0

    report = {
        "generated_at": "2026-12-06",
        "decision": "no-go",
        "api": "google_mlkit_entity_extraction",
        "supported_entity_types": [
            "address", "dateTime", "email", "flightNumber", "iban", "isbn",
            "money", "paymentCard", "phone", "trackingNumber", "url",
        ],
        "corpus": {
            "cases": len(cases),
            "directories": dirs,
            "spans": sum(v["gt"] for v in by_type.values()),
        },
        "by_type": {
            typ: {
                "gt": v["gt"],
                "supported_by_mlkit": v["supported"],
                "recall_ceiling": round(ratio(v["supported"], v["gt"]), 4),
                "mlkit_entity": SUPPORTED_PII_TYPES.get(typ),
            }
            for typ, v in sorted(by_type.items())
        },
        "by_slice": {
            name: {
                "cases": v["cases"],
                "gt": v["gt"],
                "supported_by_mlkit": v["supported"],
                "recall_ceiling": round(ratio(v["supported"], v["gt"]), 4),
                "by_type": {
                    typ: {
                        "gt": tv["gt"],
                        "supported_by_mlkit": tv["supported"],
                        "recall_ceiling": round(ratio(tv["supported"], tv["gt"]), 4),
                    }
                    for typ, tv in sorted(by_slice_type[name].items())
                },
            }
            for name, v in sorted(by_slice.items())
        },
        "unsupported_examples": unsupported_values[:20],
    }

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as fh:
        json.dump(report, fh, ensure_ascii=False, indent=2)
        fh.write("\n")

    total_gt = report["corpus"]["spans"]
    total_supported = sum(v["supported"] for v in by_type.values())
    print(f"[mlkit_entity_coverage] casos: {len(cases)} · spans: {total_gt}")
    print(f"[mlkit_entity_coverage] techo de recall global: {ratio(total_supported, total_gt):.4f}")
    print()
    print(f"{'Tipo':<12} {'GT':>6} {'Cubiertos':>10} {'Techo':>8}  Entidad ML Kit")
    for typ, v in report["by_type"].items():
        print(f"{typ:<12} {v['gt']:>6} {v['supported_by_mlkit']:>10} "
              f"{v['recall_ceiling']:>8.4f}  {v['mlkit_entity'] or '—'}")
    print()
    print(f"{'Slice':<12} {'Casos':>6} {'GT':>6} {'Cubiertos':>10} {'Techo':>8}")
    for name, v in report["by_slice"].items():
        print(f"{name:<12} {v['cases']:>6} {v['gt']:>6} {v['supported_by_mlkit']:>10} "
              f"{v['recall_ceiling']:>8.4f}")
    print()
    print(f"[mlkit_entity_coverage] informe: {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
