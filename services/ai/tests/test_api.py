from __future__ import annotations

import io
import os
import wave

from fastapi.testclient import TestClient

from app.main import app

TOKEN = {"X-Internal-Token": os.environ["AI_TOKEN"]}


def client() -> TestClient:
    return TestClient(app)


def tiny_png() -> bytes:
    from PIL import Image

    buf = io.BytesIO()
    Image.new("RGB", (2, 2), "white").save(buf, format="PNG")
    return buf.getvalue()


def tiny_wav() -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(16000)
        out.writeframes(b"\x00\x00" * 160)
    return buf.getvalue()


def test_healthz() -> None:
    r = client().get("/healthz")
    assert r.status_code == 200
    assert r.json()["status"] == "ok"


def test_deid_requires_internal_token() -> None:
    r = client().post("/v1/deid/scan", json={"text": "Paciente: Ana Pérez"})
    assert r.status_code == 401


def test_internal_token_empty_fails_closed(monkeypatch) -> None:
    from app.core.config import settings

    monkeypatch.setattr(settings, "internal_token", "")
    r = client().post(
        "/v1/deid/scan",
        json={"text": "x"},
        headers={"X-Internal-Token": "cualquiera"},
    )
    assert r.status_code == 401


def test_deid_rejects_unknown_fields() -> None:
    r = client().post(
        "/v1/deid/scan",
        json={"text": "x", "patient_name": "Ana"},
        headers=TOKEN,
    )
    assert r.status_code == 422


def test_deid_display_roundtrip() -> None:
    r = client().post(
        "/v1/deid/scan",
        json={"text": "Paciente: Ana Pérez, C.I. V-9876543", "mode": "display"},
        headers=TOKEN,
    )
    assert r.status_code == 200
    body = r.json()
    assert "Ana Pérez" not in body["text"]
    assert body["mapping"]
    assert body["entities"]


def test_deid_batch_requires_internal_token() -> None:
    r = client().post("/v1/deid/scan-multi", json={"texts": ["Paciente: Ana Pérez"]})
    assert r.status_code == 401


def test_deid_batch_redacts_all_texts_with_shared_tokens() -> None:
    r = client().post(
        "/v1/deid/scan-multi",
        json={
            "texts": [
                "Paciente: Ana Pérez, C.I. V-9876543",
                "Bloque OCR: ANA PÉREZ, cédula V-9876543",
            ],
            "mode": "display",
        },
        headers=TOKEN,
    )
    assert r.status_code == 200
    body = r.json()
    assert len(body["texts"]) == 2
    assert "Ana Pérez" not in body["texts"][0]
    assert "ANA PÉREZ" not in body["texts"][1]
    assert "[PACIENTE_1]" in body["texts"][0]
    assert "[PACIENTE_1]" in body["texts"][1]
    assert "[DOC_1]" in body["texts"][0]
    assert "[DOC_1]" in body["texts"][1]
    assert body["mapping"]["[PACIENTE_1]"] == "Ana Pérez"
    assert body["meta"]["texts"] == 2


def test_deid_batch_rejects_empty_and_oversized() -> None:
    empty = client().post("/v1/deid/scan-multi", json={"texts": []}, headers=TOKEN)
    assert empty.status_code == 422

    oversized = client().post(
        "/v1/deid/scan-multi",
        json={"texts": ["x" * 200_001 for _ in range(3)]},
        headers=TOKEN,
    )
    assert oversized.status_code == 422


def test_deid_batch_rejects_unknown_fields() -> None:
    r = client().post(
        "/v1/deid/scan-multi",
        json={"texts": ["Paciente: Ana Pérez"], "patient_name": "Ana"},
        headers=TOKEN,
    )
    assert r.status_code == 422


def test_ocr_rejects_unknown_format() -> None:
    r = client().post(
        "/v1/ocr",
        files={"file": ("nota.txt", b"hola", "text/plain")},
        headers=TOKEN,
    )
    assert r.status_code == 415


def test_ocr_rejects_heic_format() -> None:
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.heic", b"fake", "image/heic")},
        headers=TOKEN,
    )
    assert r.status_code == 415


def test_correlation_id_is_echoed() -> None:
    r = client().get("/healthz", headers={"X-Correlation-ID": "corr-test-123"})
    assert r.status_code == 200
    assert r.headers["X-Correlation-ID"] == "corr-test-123"


def test_correlation_id_is_generated_when_missing() -> None:
    r = client().get("/healthz")
    assert r.status_code == 200
    assert r.headers.get("X-Correlation-ID")


def test_ocr_failure_is_generic_and_scrubbed(monkeypatch, caplog) -> None:
    from app.api import ocr as ocr_api

    def boom(*args, **kwargs):
        raise RuntimeError(
            "Paciente Ana Pérez C.I. V-12345678 /tmp/nota.png http://ai-ocr:8000"
        )

    monkeypatch.setattr(ocr_api.ocr_rapid, "extract_image", boom)
    caplog.set_level("ERROR", logger="mednexo.ai")

    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.png", tiny_png(), "image/png")},
        headers=TOKEN,
    )

    assert r.status_code == 500
    assert r.json()["detail"] == "ocr_failed"
    for forbidden in ["Paciente", "Ana", "V-12345678", "/tmp", "ai-ocr"]:
        assert forbidden not in r.text
        assert forbidden not in caplog.text
    assert "ocr_failed" in caplog.text
    assert "correlation_id=" in caplog.text


def test_asr_failure_is_generic_and_scrubbed(monkeypatch, caplog) -> None:
    from app.api import asr as asr_api

    def boom(*args, **kwargs):
        raise RuntimeError(
            "Paciente Ana Pérez C.I. V-12345678 /tmp/audio.wav http://ai-asr:8000"
        )

    monkeypatch.setattr(asr_api.asr_whisper, "transcribe_path", boom)
    caplog.set_level("ERROR", logger="mednexo.ai")

    r = client().post(
        "/v1/asr",
        files={"file": ("audio.wav", tiny_wav(), "audio/wav")},
        headers=TOKEN,
    )

    assert r.status_code == 500
    assert r.json()["detail"] == "asr_failed"
    for forbidden in ["Paciente", "Ana", "V-12345678", "/tmp", "ai-asr"]:
        assert forbidden not in r.text
        assert forbidden not in caplog.text
    assert "asr_failed" in caplog.text


def test_deid_failure_is_generic_and_scrubbed(monkeypatch, caplog) -> None:
    from app.api import deid as deid_api

    def boom(*args, **kwargs):
        raise deid_api.deid.ResidualPII(
            "Paciente Ana Pérez C.I. V-12345678 /tmp/nota.png"
        )

    monkeypatch.setattr(deid_api.deid, "redact", boom)
    caplog.set_level("ERROR", logger="mednexo.ai")

    r = client().post(
        "/v1/deid/scan",
        json={"text": "x", "mode": "display"},
        headers=TOKEN,
    )

    assert r.status_code == 500
    assert r.json()["detail"] == "residual_pii"
    for forbidden in ["Paciente", "Ana", "V-12345678", "/tmp"]:
        assert forbidden not in r.text
        assert forbidden not in caplog.text
    assert "deid_residual_pii" in caplog.text


def test_ocr_preprocess_scales_both_directions() -> None:
    import cv2
    import numpy as np

    from app.adapters.ocr_tesseract import preprocess

    small = np.full((400, 800, 3), 255, dtype=np.uint8)
    ok_small, buf_small = cv2.imencode(".png", small)
    assert ok_small
    out_small = preprocess(buf_small.tobytes())
    assert max(out_small.shape[:2]) == 1600

    large = np.full((3000, 4000, 3), 255, dtype=np.uint8)
    ok_large, buf_large = cv2.imencode(".png", large)
    assert ok_large
    out_large = preprocess(buf_large.tobytes())
    assert max(out_large.shape[:2]) == 2400


def test_health_endpoints_are_minimal() -> None:
    for path in ("/healthz", "/readyz"):
        r = client().get(path)
        assert r.status_code == 200
        assert r.json() == {"status": "ok"}


def test_debug_rejected_outside_dev(monkeypatch) -> None:
    from app.core.config import settings
    from app.main import create_app

    monkeypatch.setattr(settings, "environment", "production")
    prod_app = create_app()
    r = TestClient(prod_app).post(
        "/v1/deid/scan",
        json={"text": "Paciente: Ana Pérez", "debug": True},
        headers=TOKEN,
    )
    assert r.status_code == 403
    assert "Ana Pérez" not in r.text


def test_debug_allowed_in_dev() -> None:
    r = client().post(
        "/v1/deid/scan",
        json={"text": "Paciente: Ana Pérez", "debug": True},
        headers=TOKEN,
    )
    assert r.status_code == 200
    assert r.json()["spans"]


def test_rate_limit_by_ip(monkeypatch) -> None:
    from app.core.config import settings
    from app.main import create_app

    monkeypatch.setattr(settings, "rate_limit_ip_rpm", 2)
    monkeypatch.setattr(settings, "rate_limit_rpm", 1000)
    limited = TestClient(create_app())

    assert limited.get("/healthz").status_code == 200
    assert limited.get("/healthz").status_code == 200
    blocked = limited.get("/healthz")
    assert blocked.status_code == 429
    assert blocked.headers.get("Retry-After")


def test_rate_limit_by_token(monkeypatch) -> None:
    from app.core.config import settings
    from app.main import create_app

    monkeypatch.setattr(settings, "rate_limit_ip_rpm", 1000)
    monkeypatch.setattr(settings, "rate_limit_rpm", 2)
    limited = TestClient(create_app())

    for _ in range(2):
        assert (
            limited.post(
                "/v1/deid/scan", json={"text": "texto"}, headers=TOKEN
            ).status_code
            == 200
        )
    blocked = limited.post("/v1/deid/scan", json={"text": "texto"}, headers=TOKEN)
    assert blocked.status_code == 429
    assert blocked.headers.get("Retry-After")


def test_upload_rejects_payload_over_quota(monkeypatch) -> None:
    from app.core.config import settings

    monkeypatch.setattr(settings, "max_upload_mb", 1)
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.png", b"x" * (1024 * 1024 + 1), "image/png")},
        headers=TOKEN,
    )
    assert r.status_code == 413


def test_upload_requires_content_length(monkeypatch) -> None:
    from app.core.config import settings

    monkeypatch.setattr(settings, "max_upload_mb", 1)
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.png", b"x", "image/png")},
        headers={**TOKEN, "Content-Length": str(3 * 1024 * 1024)},
    )
    assert r.status_code == 413
