#!/usr/bin/env python3
"""Benchmark de OCR: CER, coincidencia exacta, términos clínicos y latencia."""

from __future__ import annotations

import argparse
import glob
import json
import os
import statistics
import sys
import time

import httpx
from rapidfuzz.distance import Levenshtein

HERE = os.path.dirname(os.path.abspath(__file__))

TERMS = [
    "hemoglobina", "hematocrito", "leucocitos", "plaquetas", "glicemia",
    "creatinina", "urea", "sodio", "potasio", "colesterol", "triglicéridos",
    "bilirrubina", "tsh", "hba1c", "pcr", "resultados",
]


def norm(text: str) -> str:
    return " ".join(text.lower().split())


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default="http://127.0.0.1:8001/v1/ocr")
    parser.add_argument("--token", default=os.environ.get("AI_TOKEN", ""))
    parser.add_argument("--dir", default=os.path.join(HERE, "fixtures", "ocr"))
    parser.add_argument("--out", default=os.path.join(HERE, "results"))
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--psm", type=int, default=6)
    args = parser.parse_args()
    if not args.token:
        print("[run_ocr] falta --token o la variable AI_TOKEN", file=sys.stderr)
        return 1

    cases = sorted(glob.glob(os.path.join(args.dir, "*.json")))
    if args.limit:
        cases = cases[: args.limit]
    if not cases:
        print("[run_ocr] no hay fixtures. Ejecuta: make bench-dataset")
        return 1

    cers: list[float] = []
    latencies: list[int] = []
    exact = 0
    term_total = term_ok = 0
    rows: list[dict] = []
    started = time.time()

    with httpx.Client(timeout=180) as client:
        for path in cases:
            with open(path, encoding="utf-8") as fh:
                case = json.load(fh)
            image = os.path.join(args.dir, case["image"])
            with open(image, "rb") as fh:
                files = {"file": (case["image"], fh, "image/png")}
                data = {"lang": "spa+eng", "psm": str(args.psm)}
                resp = client.post(args.url, files=files, data=data, headers={"X-Internal-Token": args.token})

            if resp.status_code != 200:
                print(f"[run_ocr] {case['id']}: HTTP {resp.status_code} {resp.text[:120]}")
                continue

            body = resp.json()
            ref = norm(case["text"])
            hyp = norm(body["text"])
            cer = Levenshtein.distance(ref, hyp) / max(len(ref), 1)
            cers.append(cer)
            exact += int(ref == hyp)
            latencies.append(int(body["meta"].get("latency_ms", 0)))

            low_ref, low_hyp = ref, hyp
            for term in TERMS:
                if term in low_ref:
                    term_total += 1
                    term_ok += int(term in low_hyp)

            rows.append({"id": case["id"], "cer": round(cer, 4), "chars": len(ref)})

    if not cers:
        print("[run_ocr] ninguna respuesta válida")
        return 2

    report = {
        "cases": len(cers),
        "cer_mean": round(statistics.mean(cers), 4),
        "cer_median": round(statistics.median(cers), 4),
        "cer_p90": round(sorted(cers)[int(len(cers) * 0.9)], 4),
        "exact_match": round(exact / len(cers), 4),
        "clinical_term_recall": round(term_ok / term_total, 4) if term_total else 1.0,
        "latency_ms_p50": sorted(latencies)[len(latencies) // 2],
        "psm": args.psm,
        "elapsed_s": round(time.time() - started, 1),
        "per_case": rows,
    }

    os.makedirs(args.out, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    with open(os.path.join(args.out, f"ocr-psm{args.psm}-{stamp}.json"), "w", encoding="utf-8") as fh:
        json.dump(report, fh, ensure_ascii=False, indent=2)

    print("\n=== OCR ===")
    print(f"casos: {report['cases']}  psm: {args.psm}")
    print(f"CER medio: {report['cer_mean']:.4f}  mediana: {report['cer_median']:.4f}  p90: {report['cer_p90']:.4f}")
    print(f"coincidencia exacta: {report['exact_match']:.2%}")
    print(f"recall de términos clínicos: {report['clinical_term_recall']:.2%}")
    print(f"latencia p50: {report['latency_ms_p50']} ms")
    return 0


if __name__ == "__main__":
    sys.exit(main())
