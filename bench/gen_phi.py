#!/usr/bin/env python3
"""Construye el corpus de evaluación de anonimización (250+ casos)."""

from __future__ import annotations

import glob
import json
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import narratives  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OCR_DIR = os.path.join(HERE, "fixtures", "ocr")
OUT = os.path.join(HERE, "fixtures", "deid")


def main() -> int:
    os.makedirs(OUT, exist_ok=True)
    for old in glob.glob(os.path.join(OUT, "*.json")):
        os.remove(old)

    count = 0

    for path in sorted(glob.glob(os.path.join(OCR_DIR, "*.json"))):
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
        case = {
            "id": f"ocr-{doc['id']}",
            "kind": "ocr_text",
            "text": doc["text"],
            "spans": doc["spans"],
        }
        _write(case)
        count += 1

    rng = random.Random(11)
    for i in range(220):
        text, spans = narratives.case(rng, i)
        _write({"id": f"nar-{i:03d}", "kind": "narrative", "text": text, "spans": spans})
        count += 1

    print(f"[gen_phi] {count} casos en {OUT}")
    return 0


def _write(case: dict) -> None:
    with open(os.path.join(OUT, f"{case['id']}.json"), "w", encoding="utf-8") as fh:
        json.dump(case, fh, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    raise SystemExit(main())
