from __future__ import annotations

import asyncio
import io
import stat
import tempfile

import pytest
from fastapi import HTTPException
from starlette.datastructures import UploadFile

from app.core.uploads import check_content_length, save_upload_with_quota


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
