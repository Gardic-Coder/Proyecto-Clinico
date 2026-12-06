"""Guiones clínicos sintéticos con spans de PHI, compartidos por DeID y ASR."""

from __future__ import annotations

import random
from dataclasses import dataclass

import data


@dataclass
class Piece:
    text: str
    phi: str | None = None


def _assemble(lines: list[list[Piece]]) -> tuple[str, list[dict]]:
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


def case(rng: random.Random, index: int) -> tuple[str, list[dict]]:
    name = data.name(rng)
    cedula = data.cedula(rng)
    phone = data.phone(rng)
    email = data.email(rng, name)
    address = rng.choice(data.ADDRESSES)
    doctor = rng.choice(data.DOCTORS)
    lab = rng.choice(data.LABS)
    symptom = rng.choice(data.SYMPTOMS)
    disease = rng.choice(data.DISEASES)
    drug, dose = rng.choice(data.DRUGS)
    age = rng.randint(18, 85)
    date1, date2 = data.date(rng), data.date(rng)

    template = index % 3

    if template == 0:
        lines = [
            [Piece("INGRESO")],
            [
                Piece("Paciente "),
                Piece(name, "PERSON"),
                Piece(f", de {age} años, C.I. "),
                Piece(cedula, "CEDULA"),
                Piece(", teléfono "),
                Piece(phone, "TELEFONO"),
                Piece("."),
            ],
            [Piece(f"Motivo de consulta: {symptom}.")],
            [Piece(f"Antecedentes personales: {disease}. Alergia a penicilina.")],
            [
                Piece("Examen físico: TA 130/85 mmHg, FC 88 lpm, T 37.2 °C, SatO2 97%."),
            ],
            [Piece(f"Impresión diagnóstica: {disease} descompensada.")],
            [Piece(f"Plan: iniciar {drug} {dose}. Control en 7 días.")],
            [
                Piece("Médico tratante: "),
                Piece(doctor, "PERSON"),
                Piece(f". Estudio solicitado en "),
                Piece(lab, "ORG"),
                Piece("."),
            ],
            [Piece("Fecha de ingreso: "), Piece(date1, "FECHA"), Piece(".")],
        ]
    elif template == 1:
        lines = [
            [Piece("EVOLUCIÓN")],
            [
                Piece("Paciente "),
                Piece(name, "PERSON"),
                Piece(", C.I. "),
                Piece(cedula, "CEDULA"),
                Piece(f", evoluciona favorablemente. Refiere mejoría de {symptom}."),
            ],
            [Piece("Signos vitales estables, afebril, tolerando vía oral.")],
            [Piece(f"Se ajusta {drug} a {dose}. Se solicita control de laboratorio.")],
            [
                Piece("Familiar de contacto: "),
                Piece(name, "PERSON"),
                Piece(", teléfono "),
                Piece(phone, "TELEFONO"),
                Piece("."),
            ],
            [Piece(f"Correo para resultados: "), Piece(email, "EMAIL")],
            [Piece(f"Dirección registrada: "), Piece(address, "DIRECCION")],
            [
                Piece("Firma: "),
                Piece(doctor, "PERSON"),
                Piece(", "),
                Piece(lab, "ORG"),
                Piece("."),
            ],
        ]
    else:
        lines = [
            [Piece("CONSULTA AMBULATORIA")],
            [
                Piece("Se recibe paciente "),
                Piece(name, "PERSON"),
                Piece(f", {age} años, quien presenta {symptom}."),
            ],
            [Piece(f"Antecedente de {disease}. Niega alergias medicamentosas.")],
            [
                Piece("Se indica "),
                Piece(drug, None),
                Piece(f" {dose}. "),
                Piece("Solicito laboratorio en "),
                Piece(lab, "ORG"),
                Piece("."),
            ],
            [
                Piece("Datos de contacto: "),
                Piece(phone, "TELEFONO"),
                Piece(" / "),
                Piece(email, "EMAIL"),
            ],
            [Piece("Dirección: "), Piece(address, "DIRECCION")],
            [Piece("Próxima cita: "), Piece(date2, "FECHA"), Piece(". Evaluado por "), Piece(doctor, "PERSON"), Piece(".")],
        ]

    return _assemble(lines)


_SPOKEN_DIGITS = {
    "0": "cero",
    "1": "uno",
    "2": "dos",
    "3": "tres",
    "4": "cuatro",
    "5": "cinco",
    "6": "seis",
    "7": "siete",
    "8": "ocho",
    "9": "nueve",
}


def _spoken_number(raw: str) -> str:
    return " ".join(_SPOKEN_DIGITS[digit] for digit in raw if digit.isdigit())


def table_case(rng: random.Random, index: int) -> tuple[str, list[dict]]:
    """Reporte de laboratorio tabular: PII en cabecera, cifras en el cuerpo."""
    name = data.name(rng)
    cedula = data.cedula(rng)
    phone = data.phone(rng)
    email = data.email(rng, name)
    address = rng.choice(data.ADDRESSES)
    lab = rng.choice(data.LABS)
    emitted = data.date(rng)
    rows = rng.sample(data.ANALYTES, k=8)

    lines = [
        [Piece("REPORTE DE LABORATORIO CLÍNICO")],
        [
            Piece("Paciente: "),
            Piece(name, "PERSON"),
            Piece("   C.I.: "),
            Piece(cedula, "CEDULA"),
        ],
        [
            Piece("Teléfono: "),
            Piece(phone, "TELEFONO"),
            Piece("   Correo: "),
            Piece(email, "EMAIL"),
        ],
        [Piece("Dirección: "), Piece(address, "DIRECCION")],
        [Piece("Fecha de emisión: "), Piece(emitted, "FECHA")],
        [Piece("Analito | Resultado | Unidad | Referencia")],
    ]
    for analyte, value, unit, reference in rows:
        lines.append([Piece(f"{analyte} | {value} | {unit} | {reference}")])
    lines.append([Piece("Validado por "), Piece(lab, "ORG"), Piece(".")])
    return _assemble(lines)


def dictation_case(rng: random.Random, index: int) -> tuple[str, list[dict]]:
    """Dictado con identificadores hablados dígito a dígito."""
    name = data.name(rng)
    companion = data.name(rng)
    cedula = "".join(str(rng.randint(1, 9)) + "".join(str(rng.randint(0, 9)) for _ in range(7)))
    phone = f"04{rng.randint(12, 26)}{''.join(str(rng.randint(0, 9)) for _ in range(7))}"
    spoken_cedula = _spoken_number(cedula)
    spoken_phone = _spoken_number(phone)
    email = data.email(rng, name)
    address = rng.choice(data.ADDRESSES)
    date = data.date(rng)

    lines = [
        [Piece("TRANSCRIPCIÓN DE DICTADO")],
        [Piece("Mi nombre es "), Piece(name, "PERSON"), Piece(".")],
        [Piece("Paciente: "), Piece(companion, "PERSON"), Piece(".")],
        [Piece("Su cédula es "), Piece(spoken_cedula, "CEDULA"), Piece(".")],
        [Piece("Teléfono "), Piece(spoken_phone, "TELEFONO"), Piece(".")],
        [Piece("Correo "), Piece(email, "EMAIL"), Piece(".")],
        [Piece("Dirección "), Piece(address, "DIRECCION"), Piece(".")],
        [Piece("Fecha "), Piece(date, "FECHA"), Piece(".")],
    ]
    return _assemble(lines)
