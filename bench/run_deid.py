#!/usr/bin/env python3
"""Mide la anonimización contra el corpus sintético.

Métrica principal: fuga = el valor sensible sigue apareciendo en el texto
redactado. Objetivo: 0 fugas y recall >= 0.98 en identificadores directos.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import sys
import time
import urllib.request
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
NORMALIZE = {"RIF": "ID", "LOC": "ORG"}

CLINICAL_TERMS = [
    "hemoglobina", "creatinina", "plaquetas", "leucocitos", "glicemia",
    "losartán", "metformina", "omeprazol", "acetaminofén", "ibuprofeno",
    "diagnóstico", "tratamiento", "presión arterial", "frecuencia cardíaca",
]


def post(url: str, payload: dict, token: str) -> dict:
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "X-Internal-Token": token},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=120) as resp:
        return json.loads(resp.read().decode("utf-8"))


def overlaps(a: dict, b: dict) -> bool:
    return a["start"] < b["end"] and b["start"] < a["end"]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default="http://127.0.0.1:8001/v1/deid/scan")
    parser.add_argument("--token", default=os.environ.get("AI_TOKEN", ""))
    parser.add_argument("--dir", default=os.path.join(HERE, "fixtures", "deid"))
    parser.add_argument("--out", default=os.path.join(HERE, "results"))
    args = parser.parse_args()
    if not args.token:
        print("[run_deid] falta --token o la variable AI_TOKEN", file=sys.stderr)
        return 1

    files = sorted(glob.glob(os.path.join(args.dir, "*.json")))
    if not files:
        print("[run_deid] no hay fixtures. Ejecuta: make bench-dataset")
        return 1

    stats: dict[str, dict[str, int]] = defaultdict(lambda: {"gt": 0, "leaks": 0, "detected": 0, "fp": 0})
    leaks: list[dict] = []
    latencies: list[int] = []
    clinical_total = clinical_ok = 0
    started = time.time()

    for path in files:
        with open(path, encoding="utf-8") as fh:
            case = json.load(fh)

        for mode in ("display", "egress"):
            try:
                resp = post(args.url, {"text": case["text"], "mode": mode, "debug": True}, args.token)
            except Exception as exc:  # noqa: BLE001
                print(f"[run_deid] error en {case['id']} ({mode}): {exc}")
                return 2

            redacted = resp["text"]
            detected = resp.get("spans") or []
            latencies.append(int(resp["meta"].get("latency_ms", 0)))

            ground = [
                s
                for s in case["spans"]
                if mode == "egress" or s["type"] != "FECHA"
            ]

            for span in ground:
                typ = NORMALIZE.get(span["type"], span["type"])
                stats[typ]["gt"] += 1
                if span["value"] and span["value"] in redacted:
                    stats[typ]["leaks"] += 1
                    leaks.append(
                        {
                            "case": case["id"],
                            "mode": mode,
                            "type": typ,
                            "value": span["value"],
                        }
                    )
                if any(overlaps(d, span) for d in detected):
                    stats[typ]["detected"] += 1

            for det in detected:
                if not any(overlaps(det, s) for s in case["spans"]):
                    stats[NORMALIZE.get(det["type"], det["type"])]["fp"] += 1

            if mode == "display":
                low = case["text"].lower()
                red_low = redacted.lower()
                for term in CLINICAL_TERMS:
                    if term in low:
                        clinical_total += 1
                        if term in red_low:
                            clinical_ok += 1

    total_gt = sum(v["gt"] for v in stats.values())
    total_leaks = sum(v["leaks"] for v in stats.values())
    recall = 1 - (total_leaks / total_gt) if total_gt else 0.0
    clinical_rate = clinical_ok / clinical_total if clinical_total else 1.0

    latencies.sort()
    p50 = latencies[len(latencies) // 2] if latencies else 0
    p95 = latencies[int(len(latencies) * 0.95)] if latencies else 0

    report = {
        "cases": len(files),
        "requests": len(latencies),
        "ground_truth_spans": total_gt,
        "leaks": total_leaks,
        "recall": round(recall, 4),
        "clinical_preservation": round(clinical_rate, 4),
        "latency_ms": {"p50": p50, "p95": p95},
        "by_type": {k: dict(v) for k, v in sorted(stats.items())},
        "leak_samples": leaks[:20],
        "elapsed_s": round(time.time() - started, 1),
    }

    os.makedirs(args.out, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    with open(os.path.join(args.out, f"deid-{stamp}.json"), "w", encoding="utf-8") as fh:
        json.dump(report, fh, ensure_ascii=False, indent=2)

    print("\n=== Anonimización ===")
    print(f"casos: {report['cases']}  peticiones: {report['requests']}")
    print(f"spans GT: {total_gt}  fugas: {total_leaks}  recall: {recall:.4f}")
    print(f"términos clínicos preservados: {clinical_rate:.4f}")
    print(f"latencia p50/p95: {p50} / {p95} ms")
    print("\ntipo      GT   fugas  detectados  FP")
    for typ, v in report["by_type"].items():
        print(f"{typ:<9} {v['gt']:>4} {v['leaks']:>7} {v['detected']:>11} {v['fp']:>3}")

    if leaks:
        print("\nFugas (primeras 10):")
        for leak in leaks[:10]:
            print(f"  {leak['case']} [{leak['mode']}] {leak['type']}: {leak['value']!r}")

    ok = total_leaks == 0 and recall >= 0.98
    print("\nRESULTADO:", "OK" if ok else "FALLA")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
