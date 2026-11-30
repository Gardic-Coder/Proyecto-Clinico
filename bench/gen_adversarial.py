#!/usr/bin/env python3
"""Suite adversarial (held-out) para anonimización.

Estos casos NO se usaron para desarrollar las reglas. Están escritos a mano para
cubrir variantes que el generador sintético no produce: nombres con partículas,
todo en mayúsculas, apellidos sueltos, cédulas sin prefijo, errores de OCR,
direcciones sin palabra clave, números de historia, aseguradoras, etc.

El objetivo es medir de verdad: si algo falla, se reporta.
"""

from __future__ import annotations

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from narratives import Piece, _assemble  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "fixtures", "deid_hard")

P = "PERSON"
C = "CEDULA"
T = "TELEFONO"
E = "EMAIL"
D = "DIRECCION"
I = "ID"
O = "ORG"
F = "FECHA"


def cases() -> list[tuple[str, str, list[list[Piece]]]]:
    return [
        # --- Nombres ---
        ("nombre-particula", "narrative", [[Piece("Paciente "), Piece("Juan de la Cruz Pérez", P), Piece(", 54 años.")]]),
        ("nombre-particula-2", "narrative", [[Piece("Se recibe a la paciente "), Piece("María José Peña de Rodríguez", P), Piece(" por dolor torácico.")]]),
        ("nombre-mayusculas", "narrative", [[Piece("PACIENTE: "), Piece("ANA GONZÁLEZ PÉREZ", P), Piece("\\nEDAD: 40 AÑOS")]]),
        ("nombre-sin-etiqueta", "narrative", [[Piece("El familiar "), Piece("Pedro Pérez", P), Piece(" solicita información del estado de salud.")]]),
        ("nombre-conyuge", "narrative", [[Piece("Acompaña su cónyuge "), Piece("Rosa Elena Ochoa", P), Piece(", quien refiere buen ánimo.")]]),
        ("nombre-apellido-solo", "narrative", [[Piece("Firma: Dr. "), Piece("Pérez", P), Piece("\\nMédico tratante")]]),
        ("nombre-lista", "narrative", [[Piece("Hijos: "), Piece("Ana Pérez", P), Piece(" y "), Piece("Luis Pérez", P), Piece(".")]]),
        ("nombre-dos-veces", "narrative", [[Piece("Paciente: "), Piece("Carmen Dolores Silva", P), Piece(". "), Piece("Carmen Dolores Silva", P), Piece(" refiere mejoría.")]]),
        ("nombre-sin-tilde", "narrative", [[Piece("Paciente "), Piece("Jose Perez", P), Piece(", cédula "), Piece("V-12345678", C), Piece(".")]]),
        # --- Cédulas ---
        ("cedula-sin-letra", "narrative", [[Piece("Titular de la cédula "), Piece("12.345.678", C), Piece(", acude a consulta.")]]),
        ("cedula-con-etiqueta", "narrative", [[Piece("C.I. N° "), Piece("V-8.123.456", C), Piece(" expedida en Caracas.")]]),
        ("cedula-ocr", "narrative", [[Piece("Cédula "), Piece("V-12.345.67B", C), Piece(" (dígito final ilegible).")]]),
        ("cedula-sin-puntos", "narrative", [[Piece("C.I. "), Piece("V12345678", C), Piece(".")]]),
        # --- Teléfonos ---
        ("telefono-sin-separadores", "narrative", [[Piece("Contacto: "), Piece("04121234567", T), Piece(".")]]),
        ("telefono-fijo", "narrative", [[Piece("Teléfono fijo "), Piece("0212-555.44.33", T), Piece(" extensión 12.")]]),
        ("telefono-internacional", "narrative", [[Piece("WhatsApp "), Piece("+58 414 555 1234", T), Piece(".")]]),
        # --- Emails ---
        ("email-plus", "narrative", [[Piece("Correo: "), Piece("ana.perez+clinica@correo.com", E), Piece(".")]]),
        ("email-subdominio", "narrative", [[Piece("Enviar a "), Piece("lab.resultados@salud.example.org", E), Piece(".")]]),
        # --- Direcciones ---
        ("direccion-sin-clave", "narrative", [[Piece("Reside en "), Piece("Villa Clara, casa 12, Los Teques", D), Piece(".")]]),
        ("direccion-km", "narrative", [[Piece("Domicilio: "), Piece("Km 5 vía El Junquito, sector El café", D), Piece(".")]]),
        ("direccion-con-clave", "narrative", [[Piece("Dirección: "), Piece("Av. Libertador, Edificio Centro Plaza, piso 12", D), Piece(".")]]),
        # --- Historia / expediente ---
        ("historia-n", "narrative", [[Piece("Historia N° "), Piece("123456", I), Piece(" del servicio de medicina.")]]),
        ("historia-hc", "narrative", [[Piece("H.C. "), Piece("45-6789", I), Piece(".")]]),
        ("expediente", "narrative", [[Piece("Expediente "), Piece("998877", I), Piece(" abierto en emergencia.")]]),
        # --- Organizaciones ---
        ("aseguradora", "narrative", [[Piece("Paciente afiliado a "), Piece("Seguros La Previsora", O), Piece(", póliza 112233.")]]),
        ("hospital-mencion", "narrative", [[Piece("Referido del "), Piece("Hospital Universitario de Caracas", O), Piece(".")]]),
        # --- Fechas ---
        ("fecha-consulta", "narrative", [[Piece("Consulta del "), Piece("12/03/2026", F), Piece(" con evolución favorable.")]]),
        # --- Nota completa ---
        (
            "nota-soap",
            "narrative",
            [
                [Piece("NOTA DE EVOLUCIÓN")],
                [Piece("Paciente "), Piece("Luis Alberto Salazar Mendoza", P), Piece(", de 67 años, C.I. "), Piece("V-4.567.890", C), Piece(".")],
                [Piece("Teléfono de contacto: "), Piece("0414-123.45.67", T), Piece("; correo "), Piece("luis.salazar@correo.com", E), Piece(".")],
                [Piece("Domicilio: "), Piece("Urb. La Trinidad, Calle 4, Res. Villa Clara, apto 5-B", D), Piece(".")],
                [Piece("Refiere mejoría de la disnea. TA 120/80 mmHg, FC 76 lpm.")],
                [Piece("Se ajusta losartán a 100 mg cada 12 horas. Control en 30 días.")],
                [Piece("Médico: Dr. "), Piece("José Antonio Fernández", P), Piece(", "), Piece("Hospital Universitario de Caracas", O), Piece(".")],
            ],
        ),
        (
            "nota-ingreso",
            "narrative",
            [
                [Piece("INGRESO A EMERGENCIA")],
                [Piece("Se recibe paciente "), Piece("Daniela Ramos Torres", P), Piece(", 29 años, procedente de "), Piece("Los Teques", "LOC"), Piece(".")],
                [Piece("C.I. "), Piece("E-82.879.21", C), Piece(". Historia "), Piece("778899", I), Piece(".")],
                [Piece("Acompañante: "), Piece("Jorge Ramos", P), Piece(", tel. "), Piece("0416-555.11.22", T), Piece(".")],
                [Piece("Alergia a penicilina. Se indica acetaminofén 500 mg.")],
            ],
        ),
    ]


def main() -> int:
    os.makedirs(OUT, exist_ok=True)
    for name in os.listdir(OUT):
        if name.endswith(".json"):
            os.remove(os.path.join(OUT, name))

    count = 0
    for case_id, kind, lines in cases():
        text, spans = _assemble(lines)
        for span in spans:
            if text[span["start"] : span["end"]] != span["value"]:
                print(f"[gen_adversarial] span inválido en {case_id}: {span}", file=sys.stderr)
                return 1
        with open(os.path.join(OUT, f"{case_id}.json"), "w", encoding="utf-8") as fh:
            json.dump(
                {"id": case_id, "kind": kind, "text": text, "spans": spans},
                fh,
                ensure_ascii=False,
                indent=1,
            )
        count += 1

    print(f"[gen_adversarial] {count} casos en {OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
