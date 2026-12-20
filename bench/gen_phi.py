#!/usr/bin/env python3
"""Construye el corpus de evaluación de anonimización (500+ casos).

Slices del corpus #214:

- ``narrative``: notas clínicas con PII en prosa.
- ``table``: reportes de laboratorio con PII en cabecera y cifras en el cuerpo.
- ``dictation``: identificadores dictados dígito a dígito.
- ``ocr_text``: texto OCR con ruido de reconocimiento.
- ``deid_negative``: casos sin PII que no deben redactarse (dosis, unidades,
  cifras clínicas), usados para medir falsos positivos.
"""

from __future__ import annotations

import glob
import json
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import data  # noqa: E402
import narratives  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OCR_DIR = os.path.join(HERE, "fixtures", "ocr")
OUT = os.path.join(HERE, "fixtures", "deid")
NEGATIVE_OUT = os.path.join(HERE, "fixtures", "deid_negative")

# Composición mínima exigida por #214 (se superan 500 casos en total).
NARRATIVE_CASES = 300
TABLE_CASES = 100
DICTATION_CASES = 100
NEGATIVE_CASES = 40


def main() -> int:
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(NEGATIVE_OUT, exist_ok=True)

    # En CI no se generan las imágenes OCR (requieren Pillow) y el directorio
    # llega vacío. En ese caso conservamos los casos ocr-*.json versionados para
    # que la regeneración siga siendo determinista.
    ocr_paths = sorted(glob.glob(os.path.join(OCR_DIR, "*.json")))
    preserved_ocr = 0
    for old in glob.glob(os.path.join(OUT, "*.json")):
        if not ocr_paths and os.path.basename(old).startswith("ocr-"):
            preserved_ocr += 1
            continue
        os.remove(old)
    for old in glob.glob(os.path.join(NEGATIVE_OUT, "*.json")):
        os.remove(old)

    count = 0

    for path in ocr_paths:
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
        case = {
            "id": f"ocr-{doc['id']}",
            "kind": "ocr_text",
            "text": doc["text"],
            "spans": doc["spans"],
        }
        _write(OUT, case)
        count += 1

    if not ocr_paths:
        print(
            "[gen_phi] aviso: no hay fixtures OCR en "
            f"{OCR_DIR}; se conservan {preserved_ocr} casos ocr-*.json",
            file=sys.stderr,
        )

    rng = random.Random(11)
    for i in range(NARRATIVE_CASES):
        text, spans = narratives.case(rng, i)
        _write(OUT, {"id": f"nar-{i:03d}", "kind": "narrative", "text": text, "spans": spans})
        count += 1

    for i in range(TABLE_CASES):
        text, spans = narratives.table_case(rng, i)
        _write(OUT, {"id": f"tab-{i:03d}", "kind": "table", "text": text, "spans": spans})
        count += 1

    for i in range(DICTATION_CASES):
        text, spans = narratives.dictation_case(rng, i)
        _write(OUT, {"id": f"dic-{i:03d}", "kind": "dictation", "text": text, "spans": spans})
        count += 1

    for i in range(NEGATIVE_CASES):
        _write(
            NEGATIVE_OUT,
            {
                "id": f"neg-{i:03d}",
                "kind": "negative",
                "text": _negative_case(rng, i),
                "spans": [],
                "expect_no_redaction": True,
            },
        )

    print(f"[gen_phi] {count + preserved_ocr} casos positivos en {OUT}")
    print(f"[gen_phi] {NEGATIVE_CASES} casos negativos en {NEGATIVE_OUT}")
    return 0


def _negative_case(rng: random.Random, index: int) -> str:
    """Texto clínico sin identificadores: dosis, unidades y cifras."""
    analyte, value, unit, reference = data.ANALYTES[index % len(data.ANALYTES)]
    drug, dose = data.DRUGS[index % len(data.DRUGS)]
    symptom = data.SYMPTOMS[index % len(data.SYMPTOMS)]
    disease = data.DISEASES[index % len(data.DISEASES)]
    systolic = rng.randint(100, 150)
    diastolic = rng.randint(60, 95)
    heart_rate = rng.randint(55, 105)
    temperature = round(rng.uniform(36.0, 38.5), 1)
    oxygen = rng.randint(92, 100)
    leukocytes = rng.randint(4000, 12000)
    platelets = rng.randint(150000, 450000)

    variants = [
        (
            f"CONTROL DE SIGNOS VITALES\n"
            f"TA {systolic}/{diastolic} mmHg, FC {heart_rate} lpm, "
            f"T {temperature} °C, SatO2 {oxygen}%.\n"
            f"Paciente estable, afebril, tolerando vía oral."
        ),
        (
            f"INDICACIÓN MÉDICA\n"
            f"Se administra {drug} {dose}. Control en 7 días.\n"
            f"Diagnóstico: {disease}. Síntoma: {symptom}."
        ),
        (
            f"RESULTADOS DE ANÁLISIS\n"
            f"{analyte}: {value} {unit} (referencia {reference}).\n"
            f"Leucocitos {leukocytes}/mm3, plaquetas {platelets}/mm3.\n"
            f"Sin hallazgos de alarma."
        ),
        (
            f"NOTA DE ENFERMERÍA\n"
            f"Se toma muestra para {analyte}; resultado {value} {unit}.\n"
            f"Dosis ajustada de {drug} a {dose}. Sin alergias conocidas.\n"
            f"Evolución de {symptom} favorable."
        ),
    ]
    return variants[index % len(variants)]


def _write(out_dir: str, case: dict) -> None:
    with open(os.path.join(out_dir, f"{case['id']}.json"), "w", encoding="utf-8") as fh:
        json.dump(case, fh, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    raise SystemExit(main())
