from __future__ import annotations

from fastapi.testclient import TestClient

from app.main import app

TOKEN = {"X-Internal-Token": "dev-internal-token"}


def client() -> TestClient:
    return TestClient(app)


def test_healthz() -> None:
    r = client().get("/healthz")
    assert r.status_code == 200
    assert r.json()["status"] == "ok"


def test_deid_requires_internal_token() -> None:
    r = client().post("/v1/deid/scan", json={"text": "Paciente: Ana Pérez"})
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
