from __future__ import annotations

import asyncio
import io
import os
import stat
import struct
import tempfile
import wave
import zlib

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from PIL import Image
from starlette.datastructures import UploadFile

from app.core.audio_validation import AudioTooLong, InvalidAudio, probe_audio
from app.core.image_validation import ImageTooLarge, InvalidImage, load_image
from app.core.uploads import (
    check_content_length,
    check_declared_file_size,
    save_upload_with_quota,
)
from app.main import app

TOKEN = {"X-Internal-Token": os.environ["AI_TOKEN"]}


def client() -> TestClient:
    return TestClient(app)


def tiny_png() -> bytes:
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


def _png_chunk(tag: bytes, data: bytes) -> bytes:
    return (
        struct.pack(">I", len(data))
        + tag
        + data
        + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    )


def bomb_png() -> bytes:
    signature = b"\x89PNG\r\n\x1a\n"
    ihdr = struct.pack(">IIBBBBB", 100_000, 100_000, 8, 2, 0, 0, 0)
    return (
        signature
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", zlib.compress(b""))
        + _png_chunk(b"IEND", b"")
    )


def test_content_length_required() -> None:
    with pytest.raises(HTTPException) as exc:
        check_content_length({}, 1024)
    assert exc.value.status_code == 411


@pytest.mark.parametrize(
    "headers,expected",
    [
        ({"content-length": "1025"}, 413),
        ({"content-length": "abc"}, 400),
        ({"content-length": "-1"}, 400),
    ],
)
def test_content_length_invalid(headers: dict[str, str], expected: int) -> None:
    with pytest.raises(HTTPException) as exc:
        check_content_length(headers, 1024)
    assert exc.value.status_code == expected


def test_content_length_accepts_within_limit() -> None:
    assert check_content_length({"content-length": "512"}, 1024) == 512


def _upload(data: bytes, name: str = "nota.png") -> UploadFile:
    return UploadFile(file=io.BytesIO(data), filename=name, size=len(data))


def test_save_upload_writes_private_temp_file(tmp_path, monkeypatch) -> None:
    monkeypatch.setattr(tempfile, "tempdir", str(tmp_path))
    path = asyncio.run(
        save_upload_with_quota(_upload(b"contenido"), 1024, "png")
    )
    try:
        assert path.read_bytes() == b"contenido"
        assert stat.S_IMODE(path.stat().st_mode) == 0o600
    finally:
        path.unlink(missing_ok=True)


def test_save_upload_rejects_over_quota_and_cleans_up(tmp_path, monkeypatch) -> None:
    monkeypatch.setattr(tempfile, "tempdir", str(tmp_path))
    with pytest.raises(HTTPException) as exc:
        asyncio.run(
            save_upload_with_quota(_upload(b"x" * 2048), 1024, "png")
        )
    assert exc.value.status_code == 413
    assert list(tmp_path.iterdir()) == []


def test_save_upload_rejects_empty_and_cleans_up(tmp_path, monkeypatch) -> None:
    monkeypatch.setattr(tempfile, "tempdir", str(tmp_path))
    with pytest.raises(HTTPException) as exc:
        asyncio.run(save_upload_with_quota(_upload(b""), 1024, "png"))
    assert exc.value.status_code == 400
    assert list(tmp_path.iterdir()) == []


def test_load_image_rejects_decompression_bomb(tmp_path) -> None:
    path = tmp_path / "bomb.png"
    path.write_bytes(bomb_png())
    with pytest.raises(ImageTooLarge):
        load_image(path, "png")


def test_load_image_rejects_malformed(tmp_path) -> None:
    path = tmp_path / "nota.png"
    path.write_bytes(b"no es una imagen")
    with pytest.raises(InvalidImage):
        load_image(path, "png")


def test_load_image_rejects_extension_mismatch(tmp_path) -> None:
    path = tmp_path / "foto.jpg"
    path.write_bytes(tiny_png())
    with pytest.raises(InvalidImage):
        load_image(path, "jpg")


def test_load_image_strips_polyglot_payload(tmp_path) -> None:
    path = tmp_path / "polyglot.png"
    path.write_bytes(tiny_png() + b"PK\x03\x04payload")
    img = load_image(path, "png")
    assert img.shape[0] > 0 and img.shape[1] > 0


def test_load_image_resizes_large_side(tmp_path) -> None:
    path = tmp_path / "grande.png"
    Image.new("RGB", (3000, 1000), "white").save(path, format="PNG")
    img = load_image(path, "png")
    assert max(img.shape[:2]) <= 2400


def test_probe_audio_rejects_invalid(tmp_path) -> None:
    path = tmp_path / "audio.wav"
    path.write_bytes(b"no es audio")
    with pytest.raises(InvalidAudio):
        probe_audio(path, 900)


def test_probe_audio_rejects_too_long(tmp_path) -> None:
    path = tmp_path / "audio.wav"
    path.write_bytes(tiny_wav())
    with pytest.raises(AudioTooLong):
        probe_audio(path, 0)


def test_check_declared_file_size() -> None:
    check_declared_file_size({"x-file-size": "10"}, 10)
    with pytest.raises(HTTPException) as exc:
        check_declared_file_size({"x-file-size": "11"}, 10)
    assert exc.value.status_code == 413


def test_ocr_rejects_invalid_options() -> None:
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.png", tiny_png(), "image/png")},
        data={"engine": "paddle"},
        headers=TOKEN,
    )
    assert r.status_code == 422
    assert r.json()["detail"] == "invalid_options"


def test_ocr_rejects_invalid_lang_and_psm() -> None:
    for data in ({"lang": "fr"}, {"psm": "1"}):
        r = client().post(
            "/v1/ocr",
            files={"file": ("foto.png", tiny_png(), "image/png")},
            data=data,
            headers=TOKEN,
        )
        assert r.status_code == 422
        assert r.json()["detail"] == "invalid_options"


def test_ocr_rejects_binary_with_rapidocr() -> None:
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.png", tiny_png(), "image/png")},
        data={"engine": "rapidocr", "preprocess": "binary"},
        headers=TOKEN,
    )
    assert r.status_code == 422
    assert r.json()["detail"] == "invalid_options"


def test_ocr_rejects_extension_mismatch() -> None:
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.jpg", tiny_png(), "image/jpeg")},
        headers=TOKEN,
    )
    assert r.status_code == 400
    assert r.json()["detail"] == "invalid_image"


def test_ocr_rejects_decompression_bomb() -> None:
    r = client().post(
        "/v1/ocr",
        files={"file": ("bomb.png", bomb_png(), "image/png")},
        headers=TOKEN,
    )
    assert r.status_code == 413
    assert r.json()["detail"] == "image_too_large"


def test_ocr_rejects_declared_oversize() -> None:
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.png", tiny_png(), "image/png")},
        headers={**TOKEN, "X-File-Size": "999999999"},
    )
    assert r.status_code == 413


def test_ocr_ignores_client_content_type(monkeypatch) -> None:
    from app.api import ocr as ocr_api

    monkeypatch.setattr(
        ocr_api.ocr_rapid,
        "extract_image",
        lambda *args, **kwargs: {"text": "ok", "blocks": [], "meta": {}},
    )
    r = client().post(
        "/v1/ocr",
        files={"file": ("foto.png", tiny_png(), "text/plain")},
        headers=TOKEN,
    )
    assert r.status_code == 200
    assert r.json()["text"] == "ok"


def test_asr_rejects_invalid_audio() -> None:
    r = client().post(
        "/v1/asr",
        files={"file": ("audio.wav", b"no es audio", "audio/wav")},
        headers=TOKEN,
    )
    assert r.status_code == 400
    assert r.json()["detail"] == "invalid_audio"


def test_asr_rejects_audio_too_long(monkeypatch) -> None:
    from app.core.config import settings

    monkeypatch.setattr(settings, "max_audio_seconds", 0)
    r = client().post(
        "/v1/asr",
        files={"file": ("audio.wav", tiny_wav(), "audio/wav")},
        headers=TOKEN,
    )
    assert r.status_code == 413
    assert r.json()["detail"] == "audio_too_long"
