from __future__ import annotations

import pytest

from app.adapters import deid

CASES = [
    ("Paciente: Ana Pérez, C.I. V-9876543", ["Ana Pérez", "V-9876543"]),
    ("Paciente: Ana Pérez\nC.I. V-9876543", ["Ana Pérez", "V-9876543"]),
    ("La Sra. Ana María de los Ángeles Pérez refiere dolor.", ["Ana María de los Ángeles Pérez"]),
    ("El Dr. José Antonio Fernández indica losartán 50 mg.", ["José Antonio Fernández"]),
    ("Dra. Carla Méndez / Hospital Universitario de Caracas", ["Carla Méndez", "Hospital Universitario de Caracas"]),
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
