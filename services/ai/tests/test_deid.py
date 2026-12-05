from __future__ import annotations

import pytest

from app.adapters import deid

CASES = [
    ("Paciente: Ana Pérez, C.I. V-9876543", ["Ana Pérez", "V-9876543"]),
    ("Paciente: Ana Pérez\nC.I. V-9876543", ["Ana Pérez", "V-9876543"]),
    ("La Sra. Ana María de los Ángeles Pérez refiere dolor.", ["Ana María de los Ángeles Pérez"]),
    ("El Dr. José Antonio Fernández indica losartán 50 mg.", ["José Antonio Fernández"]),
    (
        "Dra. Carla Méndez / Hospital Universitario de Caracas",
        ["Carla Méndez", "Hospital Universitario de Caracas"],
    ),
    ("Tel: 0414-123.45.67 correo: ana@correo.com", ["0414-123.45.67", "ana@correo.com"]),
    ("Teléfono +58 412 555 1234 / 0212-555.44.33", ["+58 412 555 1234", "0212-555.44.33"]),
    ("RIF: J-30123456-7", ["J-30123456-7"]),
    (
        "Urb. Los Chaguaramos, Av. Principal, Res. Los Pinos, piso 3",
        ["Los Chaguaramos", "Principal", "Los Pinos"],
    ),
]


@pytest.mark.parametrize("text,secrets", CASES)
def test_display_redaction_removes_direct_identifiers(text: str, secrets: list[str]) -> None:
    redacted, spans, mapping = deid.redact(text, "display")

    for secret in secrets:
        assert secret not in redacted, f"quedó {secret!r} en {redacted!r}"
    assert mapping, "display debe devolver mapeo reversible"
    assert all(token.startswith("[") and token.endswith("]") for token in mapping)


@pytest.mark.parametrize("text,_secrets", CASES)
def test_egress_never_returns_mapping(text: str, _secrets: list[str]) -> None:
    _redacted, _, mapping = deid.redact(text, "egress")
    assert mapping == {}


def test_residual_scan_is_clean() -> None:
    text = "Paciente: Ana Pérez, C.I. V-9876543, Dra. Carla Méndez, tel 0414-123.45.67"
    redacted, _, _ = deid.redact(text, "display")
    assert deid.scan(redacted, "display") == []


def test_lab_values_are_not_redacted() -> None:
    text = "Hemoglobina 12.5 g/dL, creatinina 1.1 mg/dL, VFG 78, leucocitos 7.800"
    redacted, spans, mapping = deid.redact(text, "display")
    assert redacted == text
    assert spans == []
    assert mapping == {}


def test_dates_only_redacted_in_egress() -> None:
    text = "Consulta del 12/03/2026 con evolución favorable."
    display, _, _ = deid.redact(text, "display")
    egress, _, _ = deid.redact(text, "egress")
    assert "12/03/2026" in display
    assert "12/03/2026" not in egress


def test_same_value_gets_same_token() -> None:
    text = "Paciente: Ana Pérez. Ana Pérez refiere cefalea."
    redacted, _, _ = deid.redact(text, "display")
    assert redacted.count("[PACIENTE_1]") == 2
    assert "[PACIENTE_2]" not in redacted


@pytest.mark.parametrize(
    "text,expected_type,fragment",
    [
        ("Mi cédula es 2 5 3 4 0 1 2 8 y tengo dolor de cabeza.", "CEDULA", "2 5 3 4 0 1 2 8"),
        ("Mi cédula es 25 34 01 28.", "CEDULA", "25 34 01 28"),
        ("Cédula 25, 340, 128.", "CEDULA", "25, 340, 128"),
        (
            "Mi cédula es veinticinco millones trescientos cuarenta mil ciento veintiocho.",
            "CEDULA",
            "veinticinco millones trescientos cuarenta mil ciento veintiocho",
        ),
        (
            "Documento dos cinco tres cuatro cero uno dos ocho.",
            "CEDULA",
            "dos cinco tres cuatro cero uno dos ocho",
        ),
        (
            "Mi cédula es 25 millones 340 mil 128.",
            "CEDULA",
            "25 millones 340 mil 128",
        ),
        ("Mi teléfono es 0 4 1 4 2 3 4 5 6 7 8.", "TELEFONO", "0 4 1 4 2 3 4 5 6 7 8"),
        ("Contacto 0414 23 45 678 por favor.", "TELEFONO", "0414 23 45 678"),
        ("Llámame al 0424, 12, 34, 567.", "TELEFONO", "0424, 12, 34, 567"),
        (
            "Teléfono cero cuatro catorce dos tres cuatro cinco seis siete ocho.",
            "TELEFONO",
            "cero cuatro catorce dos tres cuatro cinco seis siete ocho",
        ),
    ],
)
def test_spoken_cedula_and_phone_redaction(text: str, expected_type: str, fragment: str) -> None:
    redacted, spans, mapping = deid.redact(text, "display")
    assert fragment not in redacted, f"no se ocultó {fragment!r} en {redacted!r}"
    assert any(s.type == expected_type for s in spans), f"esperaba {expected_type}, obtuve {spans}"
    assert mapping


def test_common_spoken_verbs_not_redacted_as_location() -> None:
    text = "Voy a iniciar losartán 50 mg cada 12 horas. Hoy tengo presión 120/80 y plaquetas 250000."
    redacted, spans, _ = deid.redact(text, "display")
    assert "Voy" in redacted
    assert "Hoy" in redacted
    assert "250000" in redacted
    assert spans == []


def test_ocr_lab_table_and_headers_not_redacted() -> None:
    text = (
        "HEMATOLOGÍA COMPLETA\n"
        "Hemoglobina  12.5  g/dL  12.0 - 16.0\n"
        "Hematíes  4.500.000  /mm3  4.200.000 - 5.400.000\n"
        "Leucocitos  7.800  4.000 - 11.000\n"
        "PERFIL LIPÍDICO\n"
        "Evaluación de piso pélvico y sector inferior normal."
    )
    redacted, spans, _ = deid.redact(text, "display")
    assert redacted == text, f"Falsos positivos en tabla OCR: {redacted!r} ({spans})"


def test_yo_soy_and_phone_closer_context() -> None:
    text = "Hola, yo soy Juan Marcos. Mi cédula es 25.340.128 y mi teléfono es 234 56 78."
    redacted, spans, _ = deid.redact(text, "display")
    assert "Juan Marcos" not in redacted
    assert "25.340.128" not in redacted
    assert "234 56 78" not in redacted
    by_val = {s.value: s.type for s in spans}
    assert by_val.get("234 56 78") == "TELEFONO"
    assert by_val.get("25.340.128") == "CEDULA"


@pytest.mark.parametrize(
    "text,secrets",
    [
        ("Paciente: María\nRodríguez, C.I. V-9876543", ["María", "Rodríguez", "V-9876543"]),
        ("Paciente: mArÍa RoDrÍgUeZ refiere cefalea.", ["mArÍa", "RoDrÍgUeZ"]),
        ("Paciente:   María    Rodríguez refiere cefalea.", ["María", "Rodríguez"]),
        ("Paciente MARÍA RODRÍGUEZ refiere dolor.", ["MARÍA", "RODRÍGUEZ"]),
        ("Dr. LUIS GÓMEZ indica control.", ["LUIS GÓMEZ"]),
    ],
)
def test_fragmented_names_are_redacted(text: str, secrets: list[str]) -> None:
    redacted, spans, mapping = deid.redact(text, "display")
    for secret in secrets:
        assert secret not in redacted, f"quedó {secret!r} en {redacted!r}"
    assert spans, "debía detectar al menos una entidad"
    assert deid.scan(redacted, "display") == []


def test_redact_many_shares_tokens_and_scans_every_text() -> None:
    texts = [
        "Paciente: Ana Pérez",
        "Paciente: ANA PÉREZ",
        "Dr. Luis Gómez",
    ]
    redacted, spans, mapping = deid.redact_many(texts, "display")

    assert len(redacted) == len(texts)
    assert "[PACIENTE_1]" in redacted[0]
    assert "[PACIENTE_1]" in redacted[1], "la variante en mayúsculas debe compartir token"
    assert "[PACIENTE_2]" in redacted[2]
    assert "Ana Pérez" not in redacted[0]
    assert "ANA PÉREZ" not in redacted[1]
    assert "Luis Gómez" not in redacted[2]
    assert mapping["[PACIENTE_1]"] == "Ana Pérez"
    assert all(deid.scan(t, "display") == [] for t in redacted)
    assert spans


def test_redact_many_fails_closed_on_residual(monkeypatch) -> None:
    original_scan = deid.scan

    def fake_scan(text: str, mode: str = "display"):
        if "[PACIENTE_1]" in text or "[REDACTED_" in text:
            return [deid.Span(0, 3, "PERSON", "Ana", "ner")]
        return original_scan(text, mode)

    monkeypatch.setattr(deid, "scan", fake_scan)
    with pytest.raises(deid.ResidualPII):
        deid.redact_many(["Paciente: Ana Pérez", "Paciente: Otra Persona"], "display")
