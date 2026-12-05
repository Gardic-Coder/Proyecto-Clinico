from app.core.redact import scrub_for_log


def test_scrub_for_log_removes_sensitive_data() -> None:
    raw = (
        "falló Paciente Ana Pérez, C.I. V-12345678, correo ana@example.com, "
        "tel +58 412 123 4567 en /tmp/nota.png y http://ai-ocr:8000/v1/ocr "
        "dial tcp 172.18.0.5:8000: connection refused\nsegunda línea"
    )

    got = scrub_for_log(raw)

    for forbidden in [
        "Ana Pérez",
        "V-12345678",
        "ana@example.com",
        "412 123 4567",
        "/tmp/nota.png",
        "ai-ocr",
        "172.18.0.5",
    ]:
        assert forbidden not in got
    assert "[REDACTED:" in got
    assert "\n" not in got


def test_scrub_for_log_bounds_length() -> None:
    got = scrub_for_log("x" * 2000)
    assert len(got) <= 513


def test_scrub_for_log_none_and_empty() -> None:
    assert scrub_for_log(None) == ""
    assert scrub_for_log("") == ""
