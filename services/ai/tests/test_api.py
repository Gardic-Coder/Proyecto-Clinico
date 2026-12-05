from __future__ import annotations

import os

from fastapi.testclient import TestClient

from app.main import app

TOKEN = {"X-Internal-Token": os.environ["AI_TOKEN"]}


def client() -> TestClient:
    return TestClient(app)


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
