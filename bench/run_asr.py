#!/usr/bin/env python3
"""Benchmark de ASR: WER, CER, RTF y términos clínicos."""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import statistics
import sys
import time

import httpx
from rapidfuzz.distance import Levenshtein

HERE = os.path.dirname(os.path.abspath(__file__))

TERMS = [
    "paciente", "cefalea", "disnea", "fiebre", "losartán", "metformina",
    "omeprazol", "acetaminofén", "ibuprofeno", "hemoglobina", "creatinina",
    "glicemia", "plaquetas", "diagnóstico", "tratamiento", "hipertensión",
]


MONTHS = {
    "enero": "01", "febrero": "02", "marzo": "03", "abril": "04",
    "mayo": "05", "junio": "06", "julio": "07", "agosto": "08",
    "septiembre": "09", "setiembre": "09", "octubre": "10",
    "noviembre": "11", "diciembre": "12",
}

DATE_RE = re.compile(
    r"\b(\d{1,2})\s+de\s+(" + "|".join(MONTHS) + r")\s+de\s+(\d{4})\b",
    re.IGNORECASE,
)


def normalize(text: str) -> str:
    """Normaliza para comparar: sin puntuación, sin mayúsculas y fechas ISO.

    Sin esto el WER mide comas y puntos en vez de reconocimiento de voz: el TTS
    lee "07/01/2025" como "siete de enero de dos mil veinticinco" y el modelo
    devuelve exactamente eso.
    """

    def to_date(m: re.Match[str]) -> str:
        return f"{int(m.group(1)):02d}/{MONTHS[m.group(2).lower()]}/{m.group(3)}"

    text = DATE_RE.sub(to_date, text.lower())
    text = re.sub(r"[^\wáéíóúñü\s/]", " ", text)
    return re.sub(r"\s+", " ", text).strip()


def words(text: str) -> list[str]:
    return normalize(text).split()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default="http://127.0.0.1:8002/v1/asr")
    parser.add_argument("--token", default=os.environ.get("AI_TOKEN", ""))
    parser.add_argument("--dir", default=os.path.join(HERE, "fixtures", "asr"))
    parser.add_argument("--out", default=os.path.join(HERE, "results"))
    parser.add_argument("--limit", type=int, default=0)
    args = parser.parse_args()
    if not args.token:
        print("[run_asr] falta --token o la variable AI_TOKEN", file=sys.stderr)
        return 1

    cases = sorted(glob.glob(os.path.join(args.dir, "*.json")))
    if args.limit:
        cases = cases[: args.limit]
    if not cases:
        print("[run_asr] no hay fixtures. Ejecuta: make bench-dataset")
        return 1

    wers: list[float] = []
    cers: list[float] = []
    rtfs: list[float] = []
    term_total = term_ok = 0
    rows: list[dict] = []
    started = time.time()

    with httpx.Client(timeout=1800) as client:
        for path in cases:
            with open(path, encoding="utf-8") as fh:
                case = json.load(fh)
            audio = os.path.join(args.dir, case["audio"])
            with open(audio, "rb") as fh:
                files = {"file": (case["audio"], fh, "audio/wav")}
                resp = client.post(
                    args.url, files=files, data={"language": "es"}, headers={"X-Internal-Token": args.token}
                )

            if resp.status_code != 200:
                print(f"[run_asr] {case['id']}: HTTP {resp.status_code} {resp.text[:120]}")
                continue

            body = resp.json()
            ref_words = words(case["text"])
            hyp_words = words(body["text"])
            wer = Levenshtein.distance(ref_words, hyp_words) / max(len(ref_words), 1)
            ref_chars = " ".join(ref_words)
            hyp_chars = " ".join(hyp_words)
            cer = Levenshtein.distance(ref_chars, hyp_chars) / max(len(ref_chars), 1)

            duration = float(body.get("duration_s") or 0.0)
            latency = float(body["meta"].get("total_latency_ms", 0)) / 1000.0
            rtf = latency / duration if duration else 0.0

            wers.append(wer)
            cers.append(cer)
            rtfs.append(rtf)

            low = hyp_chars
            for term in TERMS:
                if term in ref_chars:
                    term_total += 1
                    term_ok += int(term in low)

            rows.append(
                {
                    "id": case["id"],
                    "wer": round(wer, 4),
                    "cer": round(cer, 4),
                    "rtf": round(rtf, 3),
                    "duration_s": round(duration, 1),
                }
            )

    if not wers:
        print("[run_asr] ninguna respuesta válida")
        return 2

    report = {
        "cases": len(wers),
        "wer_mean": round(statistics.mean(wers), 4),
        "wer_median": round(statistics.median(wers), 4),
        "cer_mean": round(statistics.mean(cers), 4),
        "rtf_mean": round(statistics.mean(rtfs), 3),
        "rtf_max": round(max(rtfs), 3),
        "clinical_term_recall": round(term_ok / term_total, 4) if term_total else 1.0,
        "elapsed_s": round(time.time() - started, 1),
        "per_case": rows,
    }

    os.makedirs(args.out, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    with open(os.path.join(args.out, f"asr-{stamp}.json"), "w", encoding="utf-8") as fh:
        json.dump(report, fh, ensure_ascii=False, indent=2)

    print("\n=== ASR ===")
    print(f"casos: {report['cases']}")
    print(f"WER medio: {report['wer_mean']:.4f}  mediana: {report['wer_median']:.4f}")
    print(f"CER medio: {report['cer_mean']:.4f}")
    print(f"RTF medio: {report['rtf_mean']:.3f}  máximo: {report['rtf_max']:.3f}")
    print(f"recall de términos clínicos: {report['clinical_term_recall']:.2%}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
