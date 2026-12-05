"""Saneamiento de detalles técnicos antes de escribirlos en logs.

El servicio de IA puede recibir texto clínico en el cuerpo de una petición o en
el nombre de un archivo. Los mensajes de excepción de OCR/ASR pueden incluir
rutas temporales, hosts internos o fragmentos de ese texto. Este módulo aplica
un scrubber fail-safe antes de loguear: reemplaza los patrones sensibles y nunca
devuelve el valor original.
"""

from __future__ import annotations

import re

_MAX_LOG_DETAIL = 512

_RULES: list[tuple[str, re.Pattern[str]]] = [
    ("email", re.compile(r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}", re.IGNORECASE)),
    (
        "national_id",
        re.compile(
            r"\b[VEJP][-.\s]?\d{6,9}\b"
            r"|\b(?:c\.?i\.?|cedula|cédula|dni|curp|nit|rif)\s*[:#-]?\s*[A-Za-z0-9.\-]{6,15}\b",
            re.IGNORECASE,
        ),
    ),
    (
        "phone",
        re.compile(
            r"\+\d{1,3}[\s.\-]?\(?\d{2,4}\)?[\s.\-]?\d{3,4}[\s.\-]?\d{3,4}"
            r"|\b0(?:412|414|416|424|426|2\d{2})[\s.\-]?\d{3}[\s.\-]?\d{4}\b"
            r"|\b\d{3}[\s.\-]\d{3}[\s.\-]\d{4}\b"
        ),
    ),
    (
        "local_path",
        re.compile(
            r"(?i)(/data/user/|/data/data/|/storage/emulated/|/sdcard/|/users/[^/\s]+"
            r"|/home/[^/\s]+|/tmp/[^\s]+|[a-z]:\\users\\|file:///)"
        ),
    ),
    ("url", re.compile(r"https?://[^\s\"']+", re.IGNORECASE)),
    ("ip", re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{2,5})?\b")),
    (
        "host_port",
        re.compile(
            r"\b(?:localhost|[a-z][a-z0-9-]*\.[a-z]{2,}|[a-z][a-z0-9-]*):\d{2,5}\b",
            re.IGNORECASE,
        ),
    ),
    (
        "clinical",
        re.compile(
            r"\b(?:paciente\s*[:\-]|historia\s+cl[ií]nica|dr\.?\s+[A-ZÁÉÍÓÚÑ]|dra\.?\s+[A-ZÁÉÍÓÚÑ])",
            re.IGNORECASE,
        ),
    ),
    (
        "clinical_name",
        re.compile(
            r"\b(?:paciente|dr\.?|dra\.?)\s+[a-záéíóúñ][a-záéíóúñ]+(?:\s+[a-záéíóúñ][a-záéíóúñ]+)?",
            re.IGNORECASE,
        ),
    ),
]


def scrub_for_log(value: object) -> str:
    """Devuelve una versión segura de [value] para logs.

    No intenta conservar el mensaje original si contiene datos sensibles: los
    patrones se reemplazan por ``[REDACTED:<regla>]``. Además colapsa saltos de
    línea y limita el tamaño para evitar inyección de logs.
    """

    text = "" if value is None else str(value)
    for name, pattern in _RULES:
        text = pattern.sub(f"[REDACTED:{name}]", text)
    text = " ".join(text.split())
    if len(text) > _MAX_LOG_DETAIL:
        text = text[:_MAX_LOG_DETAIL] + "…"
    return text
