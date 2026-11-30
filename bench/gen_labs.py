#!/usr/bin/env python3
"""Genera reportes de laboratorio sintéticos con ground truth de texto y PHI.

Renderiza con Pillow (sin dependencias de sistema) y aplica aumentos que imitan
una foto de móvil: rotación, desenfoque, contraste y compresión JPEG.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import random
import sys
from dataclasses import dataclass

from PIL import Image, ImageDraw, ImageFilter, ImageFont

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import data  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "fixtures", "ocr")

FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
]
BOLD_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
]


@dataclass
class Piece:
    text: str
    phi: str | None = None


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    for path in BOLD_CANDIDATES if bold else FONT_CANDIDATES:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default(size=size)


def build_document(rng: random.Random) -> tuple[list[list[Piece]], dict]:
    full_name = data.name(rng)
    doc = {
        "name": full_name,
        "cedula": data.cedula(rng),
        "phone": data.phone(rng),
        "email": data.email(rng, full_name),
        "rif": data.rif(rng),
        "address": rng.choice(data.ADDRESSES),
        "lab": rng.choice(data.LABS),
        "doctor": rng.choice(data.DOCTORS),
        "date": data.date(rng),
    }

    lines: list[list[Piece]] = [
        [Piece(doc["lab"], "ORG")],
        [Piece("RIF: "), Piece(doc["rif"], "ID")],
        [],
        [Piece("Paciente: "), Piece(doc["name"], "PERSON")],
        [Piece("C.I.: "), Piece(doc["cedula"], "CEDULA")],
        [Piece("Fecha: "), Piece(doc["date"], "FECHA")],
        [Piece("Teléfono: "), Piece(doc["phone"], "TELEFONO")],
        [Piece("Email: "), Piece(doc["email"], "EMAIL")],
        [Piece("Dirección: "), Piece(doc["address"], "DIRECCION")],
        [Piece("Médico solicitante: "), Piece(doc["doctor"], "PERSON")],
        [],
        [Piece("RESULTADOS DE LABORATORIO")],
        [Piece("Examen"), Piece("        Resultado        Unidad        Referencia")],
    ]

    chosen = rng.sample(data.ANALYTES, rng.randint(12, len(data.ANALYTES)))
    for name, value, unit, ref in chosen:
        lines.append([Piece(f"{name}"), Piece(f"    {value}    {unit}    {ref}")])

    lines += [
        [],
        [Piece("Observaciones: muestra procesada el "), Piece(doc["date"], "FECHA")],
        [],
        [Piece("____________________________")],
        [Piece(doc["doctor"], "PERSON")],
        [Piece("Médico responsable")],
    ]
    return lines, doc


def render(lines: list[list[Piece]], variant: int) -> Image.Image:
    base = [22, 24, 26][variant % 3]
    regular = font(base)
    bold = font(base + 4, bold=True)
    margin = [40, 56, 64][variant % 3]
    line_h = base + 12

    width, height = 940, 1320
    img = Image.new("RGB", (width, height), (252, 252, 250))
    draw = ImageDraw.Draw(img)

    y = margin
    for idx, line in enumerate(lines):
        x = margin
        is_title = idx == 0
        for piece in line:
            f = bold if is_title else regular
            draw.text((x, y), piece.text, font=f, fill=(20, 20, 20))
            x += draw.textlength(piece.text, font=f)
        y += line_h + (4 if is_title else 0)

    draw.line([(margin, margin + 66), (width - margin, margin + 66)], fill=(120, 120, 120), width=2)
    draw.line([(margin, y + 4), (width - margin, y + 4)], fill=(180, 180, 180), width=1)
    return img


def augment(img: Image.Image, rng: random.Random) -> Image.Image:
    if rng.random() < 0.75:
        img = img.rotate(rng.uniform(-2.2, 2.2), resample=Image.BICUBIC, fillcolor=(252, 252, 250))
    if rng.random() < 0.45:
        img = img.filter(ImageFilter.GaussianBlur(rng.uniform(0.3, 0.9)))
    if rng.random() < 0.6:
        factor = rng.uniform(0.88, 1.04)
        offset = rng.uniform(-10, 10)
        arr = np.asarray(img).astype(np.float32) * factor + offset
        img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    if rng.random() < 0.85:
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=rng.randint(55, 85))
        buf.seek(0)
        img = Image.open(buf).convert("RGB")
    return img


def ground_truth(lines: list[list[Piece]]) -> tuple[str, list[dict]]:
    parts: list[str] = []
    spans: list[dict] = []
    offset = 0
    for line in lines:
        for piece in line:
            if piece.phi:
                spans.append(
                    {
                        "type": piece.phi,
                        "start": offset,
                        "end": offset + len(piece.text),
                        "value": piece.text,
                    }
                )
            offset += len(piece.text)
        parts.append("".join(p.text for p in line))
        offset += 1
    return "\n".join(parts), spans


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=40)
    parser.add_argument("--seed", type=int, default=7)
    args = parser.parse_args()

    os.makedirs(OUT, exist_ok=True)
    rng = random.Random(args.seed)

    for i in range(args.count):
        lines, _doc = build_document(rng)
        variant = i % 3
        img = augment(render(lines, variant), rng)
        text, spans = ground_truth(lines)

        name = f"lab-{i:03d}"
        img.save(os.path.join(OUT, f"{name}.png"))
        with open(os.path.join(OUT, f"{name}.json"), "w", encoding="utf-8") as fh:
            json.dump(
                {
                    "id": name,
                    "kind": "ocr",
                    "variant": variant,
                    "image": f"{name}.png",
                    "text": text,
                    "spans": spans,
                },
                fh,
                ensure_ascii=False,
                indent=1,
            )

    print(f"[gen_labs] {args.count} reportes en {OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
